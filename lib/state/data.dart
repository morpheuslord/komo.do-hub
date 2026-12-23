import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_exception.dart';
import '../core/api/sockets.dart';
import '../core/models/resources.dart';
import '../core/util/json.dart';
import 'session.dart';
import 'settings.dart';

/// One read request. Equal queries share one provider and one network call.
class Query {
  const Query(this.type, [this.params = const {}]);

  final String type;
  final Map<String, dynamic> params;

  String get key => '$type ${jsonEncode(params)}';

  @override
  bool operator ==(Object other) => other is Query && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}

/// Whether the app is in the foreground. Refreshing stops in the background.
class ForegroundController extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool value) => state = value;
}

final foregroundProvider = NotifierProvider<ForegroundController, bool>(ForegroundController.new);

/// Live Updates from Komodo Core, when the session's credentials allow a
/// websocket and the person kept live updates on.
final updateSocketProvider = Provider<UpdateSocket?>((ref) {
  final s = ref.watch(sessionProvider);
  final live = ref.watch(settingsProvider.select((s) => s.liveUpdates));
  final foreground = ref.watch(foregroundProvider);
  if (s is! SignedIn || !live || !foreground) return null;
  final socket = UpdateSocket(s.profile, s.client.credentials);
  if (!socket.supported) return null;
  socket.start();
  ref.onDispose(socket.close);
  return socket;
});

final updateEventsProvider = StreamProvider<UpdateItem>((ref) {
  final socket = ref.watch(updateSocketProvider);
  if (socket == null) return const Stream.empty();
  return socket.updates.map((e) => UpdateItem(J.of(e)));
});

final socketStatusProvider = StreamProvider<SocketStatus>((ref) {
  final socket = ref.watch(updateSocketProvider);
  if (socket == null) return Stream.value(SocketStatus.offline);
  return socket.status;
});

/// Runs a read request, then refreshes it on the interval from Settings and
/// whenever a live Update arrives. Keeps showing the last good answer while
/// a refresh runs or fails.
class QueryNotifier extends AsyncNotifier<dynamic> {
  QueryNotifier(this.query);

  final Query query;
  Timer? _timer;
  Timer? _debounce;
  bool _inFlight = false;

  @override
  Future<dynamic> build() async {
    final client = ref.watch(clientProvider);
    final seconds = ref.watch(settingsProvider.select((s) => s.refreshSeconds));
    final foreground = ref.watch(foregroundProvider);
    _timer?.cancel();
    if (seconds > 0 && foreground) {
      _timer = Timer.periodic(Duration(seconds: seconds), (_) => refreshSilently());
    }
    ref.listen(updateEventsProvider, (_, next) {
      if (next.hasValue) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 700), refreshSilently);
      }
    });
    ref.onDispose(() {
      _timer?.cancel();
      _debounce?.cancel();
    });
    return _guard(() => client.read(query.type, query.params));
  }

  Future<dynamic> _guard(Future<dynamic> Function() run) async {
    try {
      return await run();
    } on AuthException catch (e) {
      if (!e.isPermission) ref.read(sessionProvider.notifier).credentialsRefused(e.message);
      rethrow;
    }
  }

  /// Refreshes without showing a loading state.
  Future<void> refreshSilently() async {
    if (_inFlight || !ref.mounted) return;
    _inFlight = true;
    try {
      final client = ref.read(clientProvider);
      final value = await _guard(() => client.read(query.type, query.params));
      if (ref.mounted) state = AsyncData(value);
    } catch (e, st) {
      // Riverpod keeps the last data next to the error.
      if (ref.mounted) state = AsyncError<dynamic>(e, st);
    } finally {
      _inFlight = false;
    }
  }

  /// Pull to refresh: resolves when the new data is in.
  Future<void> refresh() => refreshSilently();
}

final queryProvider = AsyncNotifierProvider.autoDispose.family<QueryNotifier, dynamic, Query>(
  QueryNotifier.new,
  retry: (_, _) => null,
);

/// The list of one resource type.
final resourcesProvider = Provider.autoDispose.family<AsyncValue<List<ResourceItem>>, ResourceKind>((ref, kind) {
  final v = ref.watch(queryProvider(Query(kind.listRequest)));
  final tags = ref.watch(tagNamesProvider);
  return v.whenData((raw) {
    final items = [for (final r in jList(raw)) ResourceItem(kind, r, tagNames: tags)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return items;
  });
});

/// Tag names by id, from `ListTags`.
final tagNamesProvider = Provider.autoDispose<Map<String, String>>((ref) {
  final raw = ref.watch(queryProvider(const Query('ListTags'))).value;
  return {for (final t in jList(raw)) t.oid(): t.str('name')};
});

/// Name lookup for resource ids, for showing a target's name.
final resourceNamesProvider = Provider.autoDispose<Map<String, String>>((ref) {
  final names = <String, String>{};
  for (final k in ResourceKind.values) {
    final v = ref.watch(resourcesProvider(k)).value;
    if (v == null) continue;
    for (final r in v) {
      names[r.id] = r.name;
    }
  }
  return names;
});
