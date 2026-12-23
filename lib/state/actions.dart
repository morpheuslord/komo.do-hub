import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_exception.dart';
import '../core/api/komodo_client.dart';
import '../core/models/resources.dart';
import '../core/util/json.dart';
import '../ui/widgets/feedback.dart';
import 'data.dart';
import 'session.dart';

/// The messenger of the whole app, so results of long running steps can be
/// shown after the person moved to another screen.
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// Opens the Update with this id. Set by the router.
void Function(String updateId)? openUpdate;

/// A step to run on Komodo Core.
class Execution {
  const Execution({
    required this.type,
    required this.params,
    required this.label,
    this.confirm,
    this.destructive = false,
    this.typeToConfirm,
  });

  /// The execute request, like `DeployStack`.
  final String type;
  final Map<String, dynamic> params;

  /// What the step does, in a few words: "Deploy web".
  final String label;

  /// Asks first with this message when set.
  final String? confirm;
  final bool destructive;
  final String? typeToConfirm;

  String get key => '$type:${params.values.join(',')}';
}

/// Steps started from this device that haven't finished yet, by
/// [Execution.key].
class RunningExecutions extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String key) => state = {...state, key};

  void remove(String key) => state = {...state}..remove(key);
}

final runningProvider = NotifierProvider<RunningExecutions, Set<String>>(RunningExecutions.new);

/// Runs [e] after asking when it needs a confirmation, follows the Update
/// Core starts until it finishes, and reports the result.
Future<void> runExecution(BuildContext context, Execution e) async {
  if (e.confirm != null) {
    final ok = await confirmAction(
      context,
      title: '${e.label}?',
      message: e.confirm!,
      confirmLabel: e.label,
      destructive: e.destructive,
      typeToConfirm: e.typeToConfirm,
    );
    if (!ok) return;
  }
  if (!context.mounted) return;
  // The container outlives this screen, so the step is followed to its end
  // even after the person leaves.
  final c = ProviderScope.containerOf(context, listen: false);
  final running = c.read(runningProvider.notifier);
  if (c.read(runningProvider).contains(e.key)) return;
  running.add(e.key);
  unawaited(HapticFeedback.mediumImpact());
  final client = c.read(clientProvider);
  final messenger = messengerKey.currentState;
  try {
    final res = await client.execute(e.type, e.params);
    final updates = res is List
        ? [
            for (final r in res)
              if (r is Map) J.of(r),
          ]
        : [J.of(res)];
    // A batch answers with {status, data} items.
    final first = updates.isEmpty
        ? const J({})
        : (updates.first.has('status') && updates.first.has('data') ? updates.first.obj('data') : updates.first);
    final update = UpdateItem(first);
    _show(messenger, '${e.label} started');
    c.invalidate(queryProvider);
    if (update.id.isNotEmpty && update.inProgress) {
      final done = await _follow(c, update.id);
      _report(messenger, e, done);
    } else if (update.id.isNotEmpty) {
      _report(messenger, e, update);
    }
  } on KomodoException catch (err) {
    _show(messenger, '${e.label} failed: ${err.message}', error: true);
    if (err is AuthException && !err.isPermission) {
      c.read(sessionProvider.notifier).credentialsRefused(err.message);
    }
  } finally {
    running.remove(e.key);
    c.invalidate(queryProvider);
  }
}

Future<UpdateItem?> _follow(ProviderContainer c, String id) async {
  final client = c.read(clientProvider);
  final deadline = DateTime.now().add(const Duration(minutes: 20));
  var wait = const Duration(milliseconds: 1200);
  var failures = 0;
  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(wait);
    if (c.read(sessionProvider) is! SignedIn) return null;
    try {
      final u = UpdateItem(J.of(await client.read('GetUpdate', {'id': id})));
      failures = 0;
      if (!u.inProgress) return u;
      if (wait < const Duration(seconds: 4)) wait += const Duration(milliseconds: 400);
    } on ServerException catch (e) {
      if (!e.isTransient || ++failures > 8) return null;
    } on NetworkException {
      if (++failures > 8) return null;
    }
  }
  return null;
}

void _report(ScaffoldMessengerState? messenger, Execution e, UpdateItem? u) {
  if (u == null) return;
  final ok = u.success;
  _show(
    messenger,
    ok ? '${e.label} finished' : '${e.label} failed',
    error: !ok,
    action: openUpdate == null ? null : SnackBarAction(label: 'Details', onPressed: () => openUpdate?.call(u.id)),
  );
  unawaited(ok ? HapticFeedback.lightImpact() : HapticFeedback.heavyImpact());
}

void _show(ScaffoldMessengerState? messenger, String text, {bool error = false, SnackBarAction? action}) {
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: action,
        duration: Duration(seconds: action != null ? 6 : 3),
      ),
    );
}

/// Runs a write request, like `UpdateStack` or `DeleteStack`, after asking
/// when [confirm] is set. Refreshes every query afterwards so lists and
/// details show the new state, and reports the result.
///
/// Returns the answer of Core, or null when the person cancelled or the
/// request failed.
Future<T?> runWrite<T>(
  BuildContext context, {
  required String label,
  required Future<T> Function(KomodoClient client) run,
  String? confirm,
  String? confirmLabel,
  bool destructive = false,
  String? typeToConfirm,
  String? done,
}) async {
  if (confirm != null) {
    final ok = await confirmAction(
      context,
      title: '$label?',
      message: confirm,
      confirmLabel: confirmLabel ?? label,
      destructive: destructive,
      typeToConfirm: typeToConfirm,
    );
    if (!ok) return null;
  }
  if (!context.mounted) return null;
  final c = ProviderScope.containerOf(context, listen: false);
  final messenger = messengerKey.currentState;
  try {
    final res = await run(c.read(clientProvider));
    if (done != null) _show(messenger, done);
    return res;
  } on KomodoException catch (err) {
    _show(messenger, '$label failed: ${err.message}', error: true);
    if (err is AuthException && !err.isPermission) {
      c.read(sessionProvider.notifier).credentialsRefused(err.message);
    }
    return null;
  } finally {
    c.invalidate(queryProvider);
  }
}

/// Shows an error message through the app messenger.
void showError(Object error) {
  final (title, message) = describeError(error);
  _show(messengerKey.currentState, '$title: $message', error: true);
}
