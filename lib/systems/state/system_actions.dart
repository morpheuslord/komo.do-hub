import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../state/actions.dart';
import '../../ui/widgets/feedback.dart';
import '../core/system_client.dart';
import '../ui/whereabouts.dart';
import 'system_data.dart';
import 'systems.dart';

/// A step to run on a connection.
class SystemAction {
  const SystemAction({
    required this.system,
    required this.id,
    required this.label,
    required this.run,
    this.confirm,
    this.confirmLabel,
    this.destructive = false,
    this.typeToConfirm,
    this.done,
    this.refresh,
  });

  /// The id of the connection.
  final String system;

  /// Names the step and its target, so it can't run twice at once:
  /// `start:100`.
  final String id;

  /// What it does, in a few words: "Start web".
  final String label;

  /// Does the step. Returns once it is finished on the system, not only
  /// accepted: for a task that means after its end. What it returns, if
  /// anything, is the message to show.
  final Future<String?> Function(SystemClient client) run;

  final String? confirm;
  final String? confirmLabel;
  final bool destructive;
  final String? typeToConfirm;

  /// Shown when it finished, unless [run] returned something better.
  final String? done;

  /// Called when it ended, for what isn't a [systemQueryProvider].
  final void Function(ProviderContainer container)? refresh;

  String get key => '$system:$id';
}

/// Runs [a] after asking when it needs a confirmation, and reports the
/// result, also when the person left the screen meanwhile. Returns whether
/// it finished well.
Future<bool> runSystemAction(BuildContext context, SystemAction a) async {
  if (a.confirm != null) {
    final ok = await confirmAction(
      context,
      title: '${a.label}?',
      message: a.confirm!,
      confirmLabel: a.confirmLabel ?? a.label,
      destructive: a.destructive,
      typeToConfirm: a.typeToConfirm,
      where: whereLine(context, a.system),
    );
    if (!ok) return false;
  }
  if (!context.mounted) return false;
  final c = ProviderScope.containerOf(context, listen: false);
  final running = c.read(runningProvider.notifier);
  if (c.read(runningProvider).contains(a.key)) return false;
  running.add(a.key);
  unawaited(HapticFeedback.mediumImpact());
  void refresh() {
    c.invalidate(systemQueryProvider);
    a.refresh?.call(c);
  }

  // Lists show "starting" or "stopping" meanwhile.
  final early = Timer(const Duration(milliseconds: 1500), refresh);
  try {
    final client = await c.read(systemClientProvider(a.system).future);
    final message = await a.run(client);
    showAppMessage(message ?? a.done ?? '${a.label} finished');
    unawaited(HapticFeedback.lightImpact());
    return true;
  } on SystemException catch (e) {
    showAppMessage('${a.label} failed: ${e.message}');
    unawaited(HapticFeedback.heavyImpact());
    return false;
  } catch (e) {
    // The step may be done on the server, so it can't just stay silent.
    showAppMessage('${a.label}: ${describeError(e).$2}');
    unawaited(HapticFeedback.heavyImpact());
    return false;
  } finally {
    early.cancel();
    running.remove(a.key);
    // A page of something deleted closes first instead of asking for it again.
    a.destructive ? Timer(const Duration(milliseconds: 400), refresh) : refresh();
  }
}
