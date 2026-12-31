import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../state/data.dart' show foregroundProvider;
import '../../state/settings.dart';
import '../core/system_client.dart';
import '../core/system_type.dart';
import '../registry.dart';
import 'systems.dart';

/// One GET request to a connection. Equal queries share one provider and one
/// network call, like `Query` does for Komodo.
@immutable
class SystemQuery {
  const SystemQuery(this.system, this.path, [this.query = const {}]);

  /// The id of the connection.
  final String system;
  final String path;
  final Map<String, Object?> query;

  String get _key => '$system $path ${query.entries.map((e) => '${e.key}=${e.value}').join('&')}';

  @override
  bool operator ==(Object other) => other is SystemQuery && other._key == _key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => _key;
}

/// Loads something from a connection, refreshes it on the interval from
/// Settings and keeps the last good value while a refresh runs or fails.
abstract class SystemNotifier<T> extends AsyncNotifier<T> {
  /// The id of the connection it reads from.
  String get system;

  Future<T> load(SystemClient client);

  /// A slower interval for what rarely changes or costs the system more.
  int get minimumSeconds => 0;

  Timer? _timer;
  bool _inFlight = false;

  @override
  Future<T> build() async {
    final client = ref.watch(systemClientProvider(system).future);
    final seconds = ref.watch(settingsProvider.select((s) => s.refreshSeconds));
    final foreground = ref.watch(foregroundProvider);
    _timer?.cancel();
    if (seconds > 0 && foreground) {
      final every = seconds < minimumSeconds ? minimumSeconds : seconds;
      _timer = Timer.periodic(Duration(seconds: every), (_) => refresh());
    }
    ref.onDispose(() => _timer?.cancel());
    return load(await client);
  }

  Future<void> refresh() async {
    if (_inFlight || !ref.mounted) return;
    _inFlight = true;
    try {
      final client = await ref.read(systemClientProvider(system).future);
      final value = await load(client);
      if (ref.mounted) state = AsyncData(value);
    } catch (e, st) {
      if (ref.mounted) state = AsyncError<T>(e, st);
    } finally {
      _inFlight = false;
    }
  }
}

class SystemQueryNotifier extends SystemNotifier<dynamic> {
  SystemQueryNotifier(this.query);
  final SystemQuery query;

  @override
  String get system => query.system;

  @override
  Future<dynamic> load(SystemClient client) => client.get(query.path, query: query.query);
}

final systemQueryProvider = AsyncNotifierProvider.autoDispose.family<SystemQueryNotifier, dynamic, SystemQuery>(
  SystemQueryNotifier.new,
  retry: (_, _) => null,
);

/// One look at a connection, for the control center.
class SystemHealthNotifier extends SystemNotifier<SystemHealth> {
  SystemHealthNotifier(this.system);

  @override
  final String system;

  @override
  int get minimumSeconds => 15;

  @override
  Future<SystemHealth> load(SystemClient client) {
    final type = systemType(client.profile.type);
    if (type == null) throw const ClientException('This version of the app doesn’t know this system');
    return type.health(client);
  }
}

final systemHealthProvider = AsyncNotifierProvider.autoDispose.family<SystemHealthNotifier, SystemHealth, String>(
  SystemHealthNotifier.new,
  retry: (_, _) => null,
);
