import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../state/settings.dart';
import '../core/schema_cache.dart';
import '../core/system_client.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';
import '../registry.dart';

/// A saved connection only the person can sign in to again.
class SystemSignInRequest {
  const SystemSignInRequest({required this.message, this.saved, this.code});

  /// Why the app couldn't do it by itself.
  final String message;
  final SystemCredentials? saved;

  /// A sign-in the saved password was accepted for, waiting for its code.
  final SignInNeedsCode? code;
}

@immutable
class SystemsState {
  const SystemsState({
    this.loaded = false,
    this.systems = const [],
    this.requests = const {},
    this.revisions = const {},
  });

  final bool loaded;
  final List<SystemProfile> systems;

  /// What is needed from the person, by connection id.
  final Map<String, SystemSignInRequest> requests;

  /// Counts changes of a connection's address or credentials, so its client
  /// is made anew.
  final Map<String, int> revisions;

  SystemProfile? byId(String id) => systems.where((s) => s.id == id).firstOrNull;

  SystemsState copyWith({
    bool? loaded,
    List<SystemProfile>? systems,
    Map<String, SystemSignInRequest>? requests,
    Map<String, int>? revisions,
  }) => SystemsState(
    loaded: loaded ?? this.loaded,
    systems: systems ?? this.systems,
    requests: requests ?? this.requests,
    revisions: revisions ?? this.revisions,
  );
}

/// The connections to systems other than Komodo, any number of any kind,
/// all open side by side.
///
/// Keeps each signed in: a session is made longer while it works, and a new
/// one is started with the saved password. Only a refused sign-in or a
/// second factor asks the person, and only for that connection.
class SystemsController extends Notifier<SystemsState> implements SystemKeeper {
  final _errors = <String, (DateTime, SystemException)>{};
  static const _pause = Duration(seconds: 15);

  @override
  SystemsState build() {
    unawaited(_load());
    return const SystemsState();
  }

  Future<void> _load() async {
    var systems = const <SystemProfile>[];
    try {
      systems = await ref.read(vaultProvider).systems();
    } catch (_) {
      // Komodo opens all the same, and nothing is written over what is saved.
    }
    if (!ref.mounted) return;
    // A kind this version doesn't know stays saved and isn't shown.
    state = state.copyWith(
      loaded: true,
      systems: [
        for (final s in systems)
          if (systemType(s.type) != null) s,
      ],
    );
  }

  static String newId() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Checks [credentials] against the system and saves the connection when
  /// they work. An edit replaces what is saved only then. Returns it with
  /// the version it answered.
  Future<SystemProfile> save(SystemProfile profile, SystemCredentials credentials) async {
    final type = systemType(profile.type)!;
    final client = type.client(profile, credentials);
    final String version;
    try {
      await client.check(credentials);
      version = await client.version();
    } finally {
      client.close();
    }
    final saved = profile.copyWith(
      lastVersion: version,
      username: credentials.username.isEmpty ? null : credentials.username,
    );
    // Another address can be another server, which describes itself.
    if (state.byId(saved.id)?.address != saved.address) SchemaCache.forget(system: saved.id);
    await ref.read(vaultProvider).saveSystemCredentials(saved.id, credentials);
    await _store(saved, renewClient: true);
    return saved;
  }

  /// Saves a change that needs no new sign-in, like the name.
  Future<void> update(SystemProfile profile, {bool renewClient = false}) => _store(profile, renewClient: renewClient);

  Future<void> _store(SystemProfile profile, {required bool renewClient}) async {
    final vault = ref.read(vaultProvider);
    await vault.upsertSystem(profile);
    if (renewClient) _errors.remove(profile.id);
    final systems = [...state.systems];
    final i = systems.indexWhere((s) => s.id == profile.id);
    i < 0 ? systems.add(profile) : systems[i] = profile;
    state = state.copyWith(
      systems: systems,
      requests: renewClient ? ({...state.requests}..remove(profile.id)) : null,
      revisions: renewClient ? {...state.revisions, profile.id: (state.revisions[profile.id] ?? 0) + 1} : null,
    );
  }

  Future<void> remove(String id) async {
    await ref.read(vaultProvider).removeSystem(id);
    SchemaCache.forget(system: id);
    state = state.copyWith(
      systems: [...state.systems]..removeWhere((s) => s.id == id),
      requests: {...state.requests}..remove(id),
    );
  }

  /// Whether a server holds a token that this app made there.
  Future<bool> hasMadeTokens() async {
    for (final s in state.systems) {
      if ((await credentials(s.id))?.tokenMadeHere ?? false) return true;
    }
    return false;
  }

  /// Forgets everything in memory, after the vault was wiped.
  void clear() {
    SchemaCache.forget();
    state = const SystemsState(loaded: true);
  }

  Future<SystemCredentials?> credentials(String id) => ref.read(vaultProvider).systemCredentials(id);

  /// Replaces the saved credentials with ones that were just proven to work,
  /// like a token that was made for this app.
  Future<void> replaceCredentials(String id, SystemCredentials c) async {
    final profile = state.byId(id);
    if (profile == null) return;
    await ref.read(vaultProvider).saveSystemCredentials(id, c);
    await _store(profile, renewClient: true);
  }

  @override
  Future<SystemCredentials> renew(SystemClient client, SystemCredentials used, AuthException? refusal) async {
    final profile = client.profile;
    final type = systemType(profile.type)!;
    if (refusal != null) {
      // One refused request isn't proof, so ask once more, on its own.
      try {
        await client.check(used);
        return used;
      } on AuthException catch (e) {
        if (e.isPermission) rethrow;
        refusal = e;
      }
    }
    if (used.hasToken) {
      throw _needsPerson(profile, used, '${profile.name} refused the saved token. It may have ended or been deleted');
    }
    final session = used.session;
    if (refusal == null && session != null && !session.isOver) {
      try {
        final longer = await type.extend(client, used);
        if (longer != null) return await _keep(profile, used, longer);
      } on AuthException {
        // Not extended: start a new one below.
      }
    }
    if (!used.hasPassword) {
      throw _needsPerson(profile, used, 'Your session on ${profile.name} ended. Sign in again');
    }
    final failed = _errors[profile.id];
    if (failed != null && DateTime.now().isBefore(failed.$1.add(_pause))) throw failed.$2;
    try {
      switch (await type.signIn(client, username: used.username, password: used.password!)) {
        case SignInDone(:final credentials):
          return await _keep(profile, used, credentials.copyWith(password: used.password));
        case final SignInNeedsCode code:
          throw _needsPerson(
            profile,
            used,
            code.factors.isEmpty
                ? 'This account confirms sign-ins with ${code.others.join(' or ')}, which needs a browser. '
                      'Use an API token instead'
                : 'Your session on ${profile.name} ended. Enter a new code to sign in again',
            code: code.factors.isEmpty ? null : code,
          );
      }
    } on AuthException catch (e) {
      if (state.requests.containsKey(profile.id)) rethrow;
      throw _needsPerson(profile, used, '${profile.name} refused the saved sign-in: ${e.message}');
    } on ServerException catch (e) {
      _errors[profile.id] = (DateTime.now(), e);
      rethrow;
    }
  }

  Future<SystemCredentials> _keep(SystemProfile profile, SystemCredentials used, SystemCredentials fresh) async {
    final vault = ref.read(vaultProvider);
    // Removed or signed in anew while this was running.
    final now = await vault.systemCredentials(profile.id);
    if (now == null || now.password != used.password || now.hasToken != used.hasToken) {
      throw const ClientException('This connection was closed');
    }
    await vault.saveSystemCredentials(profile.id, fresh);
    _errors.remove(profile.id);
    return fresh;
  }

  AuthException _needsPerson(SystemProfile profile, SystemCredentials saved, String message, {SignInNeedsCode? code}) {
    if (state.byId(profile.id) != null) {
      state = state.copyWith(
        requests: {
          ...state.requests,
          profile.id: SystemSignInRequest(message: message, saved: saved, code: code),
        },
      );
    }
    return AuthException(message, status: 401);
  }
}

final systemsProvider = NotifierProvider<SystemsController, SystemsState>(SystemsController.new);

final systemProfileProvider = Provider.family<SystemProfile?, String>(
  (ref, id) => ref.watch(systemsProvider.select((s) => s.byId(id))),
);

/// The open client of one connection. Made once and shared by every screen
/// of it, and made anew when its address or credentials change.
final systemClientProvider = FutureProvider.family<SystemClient, String>((ref, id) async {
  ref.watch(systemsProvider.select((s) => (s.loaded, s.revisions[id], s.byId(id)?.paused)));
  final request = ref.watch(systemsProvider.select((s) => s.requests[id]));
  // Copied first: nothing may be read from ref after the first wait.
  final vault = ref.read(vaultProvider);
  final keeper = ref.read(systemsProvider.notifier);
  final profile = ref.read(systemsProvider).byId(id);
  if (profile == null) throw const ClientException('This connection was removed');
  if (profile.paused) throw ClientException('${profile.name} is turned off in the control center');
  if (request != null) throw AuthException(request.message, status: 401);
  SystemClient? client;
  ref.onDispose(() => client?.close());
  final credentials = await vault.systemCredentials(id);
  if (credentials == null) throw AuthException('No sign-in is saved for ${profile.name}', status: 401);
  if (!ref.mounted) throw const ClientException('This connection was closed');
  return client = systemType(profile.type)!.client(profile, credentials, keeper: keeper);
}, retry: (_, _) => null);
