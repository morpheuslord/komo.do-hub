import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/credentials.dart';
import '../../core/api/komodo_client.dart';
import '../../core/models/profile.dart';
import '../../core/models/resources.dart';
import '../../core/util/json.dart';
import '../../state/data.dart' show foregroundProvider;
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/drawings/servers.dart';
import 'systems.dart';

/// How one saved Komodo Core is doing, for the control center.
class KomodoHealth {
  const KomodoHealth({required this.summary, this.problems = const [], this.note, this.figures});

  final String summary;
  final List<String> problems;

  /// Something to know that is no problem, like that it signs in when opened.
  final String? note;

  /// The average of its servers, for its drawing.
  final ServerFigures? figures;
}

/// Every saved Komodo Core, whether one is open or not.
final komodoProfilesProvider = Provider<List<ServerProfile>>((ref) {
  return switch (ref.watch(sessionProvider)) {
    SignedIn(:final profiles) => profiles,
    SignedOut(:final profiles) => profiles,
    SessionLoading() => const <ServerProfile>[],
  };
});

/// Whether there is anything beside one Komodo server, so that the list of
/// connections is the way between them.
final manyConnectionsProvider = Provider<bool>(
  (ref) => ref.watch(systemsProvider).systems.isNotEmpty || ref.watch(komodoProfilesProvider).length > 1,
);

class KomodoHealthNotifier extends AsyncNotifier<KomodoHealth> {
  KomodoHealthNotifier(this.id);

  final String id;
  Timer? _timer;
  bool _inFlight = false;

  @override
  Future<KomodoHealth> build() async {
    ref.watch(komodoProfilesProvider);
    final seconds = ref.watch(settingsProvider.select((s) => s.refreshSeconds));
    final foreground = ref.watch(foregroundProvider);
    _timer?.cancel();
    if (seconds > 0 && foreground) {
      _timer = Timer.periodic(Duration(seconds: seconds < 15 ? 15 : seconds), (_) => refresh());
    }
    ref.onDispose(() => _timer?.cancel());
    return _load();
  }

  Future<void> refresh() async {
    if (_inFlight || !ref.mounted) return;
    _inFlight = true;
    try {
      final v = await _load();
      if (ref.mounted) state = AsyncData(v);
    } catch (e, st) {
      if (ref.mounted) state = AsyncError(e, st);
    } finally {
      _inFlight = false;
    }
  }

  Future<KomodoHealth> _load() async {
    final session = ref.read(sessionProvider);
    if (session is SignedIn && session.profile.id == id) return _look(session.client);
    final profile = ref.read(komodoProfilesProvider).where((p) => p.id == id).firstOrNull;
    if (profile == null) throw const ClientException('This server was removed');
    final credentials = await ref.read(vaultProvider).credentials(id);
    if (credentials == null) throw const AuthException('No sign-in is saved for it', status: 401);
    // Without a keeper: only looking doesn't start a new session.
    final client = await KomodoClient.create(profile, credentials);
    try {
      if (credentials is JwtCredentials && (credentials.jwt.isEmpty || credentials.isExpired)) {
        await client.version();
        return const KomodoHealth(summary: 'Reachable', note: 'Signs in when you open it');
      }
      return await _look(client);
    } on AuthException {
      if (credentials is JwtCredentials && credentials.canSignIn) {
        return const KomodoHealth(summary: 'Reachable', note: 'Signs in when you open it');
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  Future<KomodoHealth> _look(KomodoClient client) async {
    final servers = [
      for (final r in jList(await client.read(ResourceKind.server.listRequest))) ResourceItem(ResourceKind.server, r),
    ];
    final stacks = J.of(await client.read('GetStacksSummary'));
    final lost = [
      for (final s in servers)
        if (linkOf(s) == Link.lost) s.name,
    ];
    final up = [
      for (final s in servers)
        if (linkOf(s) == Link.ok) figuresOf(s),
    ];
    double mean(double Function(ServerFigures f) of) => up.isEmpty ? 0 : up.map(of).reduce((a, b) => a + b) / up.length;
    final running = stacks.integer('running'), total = stacks.integer('total');
    return KomodoHealth(
      summary: '${servers.length} ${servers.length == 1 ? 'server' : 'servers'}, $running of $total stacks running',
      problems: [for (final name in lost) '$name can’t be reached'],
      figures: ServerFigures(
        name: client.profile.name,
        cpu: mean((f) => f.cpu),
        memory: mean((f) => f.memory),
        disk: mean((f) => f.disk),
        disks: [for (final f in up) f.disk],
        traffic: true,
      ),
    );
  }
}

final komodoHealthProvider = AsyncNotifierProvider.autoDispose.family<KomodoHealthNotifier, KomodoHealth, String>(
  KomodoHealthNotifier.new,
  retry: (_, _) => null,
);
