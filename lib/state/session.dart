import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_exception.dart';
import '../core/api/credentials.dart';
import '../core/api/komodo_client.dart';
import '../core/models/profile.dart';
import 'settings.dart';

/// Where the app stands with Komodo Core.
sealed class SessionState {
  const SessionState();
}

final class SessionLoading extends SessionState {
  const SessionLoading();
}

/// No server is connected. [profiles] are the servers saved before.
final class SignedOut extends SessionState {
  const SignedOut({this.profiles = const [], this.reason});
  final List<ServerProfile> profiles;

  /// Why the last session ended, when it wasn't the person's choice.
  final String? reason;
}

final class SignedIn extends SessionState {
  const SignedIn({required this.profile, required this.client, required this.profiles});
  final ServerProfile profile;
  final KomodoClient client;
  final List<ServerProfile> profiles;
}

class SessionController extends Notifier<SessionState> {
  @override
  SessionState build() {
    ref.onDispose(() {
      final s = state;
      if (s is SignedIn) s.client.close();
    });
    unawaited(_restore());
    return const SessionLoading();
  }

  Future<void> _restore() async {
    final vault = ref.read(vaultProvider);
    final profiles = await vault.profiles();
    final activeId = await vault.activeProfileId();
    final active = profiles.where((p) => p.id == activeId).firstOrNull;
    if (active == null) {
      state = SignedOut(profiles: profiles);
      return;
    }
    final creds = await vault.credentials(active.id);
    if (creds == null) {
      state = SignedOut(profiles: profiles);
      return;
    }
    if (creds is JwtCredentials && creds.isExpired) {
      await vault.deleteCredentials(active.id);
      state = SignedOut(profiles: profiles, reason: 'Your session on ${active.name} ended. Sign in again');
      return;
    }
    // Credentials are only kept after a successful connection, so open the
    // session right away and let the screens report any network problem.
    final client = await KomodoClient.create(active, creds);
    state = SignedIn(profile: active, client: client, profiles: profiles);
  }

  /// Checks the credentials against Komodo Core and, if they work, saves the
  /// server and makes it the active one. Returns the Core version.
  Future<String> connect(ServerProfile profile, Credentials credentials) async {
    final client = await KomodoClient.create(profile, credentials);
    try {
      final version = await client.version();
      // GetVersion is open to anyone; /user proves the credentials work.
      await client.user();
      final saved = profile.copyWith(lastVersion: version);
      final vault = ref.read(vaultProvider);
      await vault.upsertProfile(saved);
      await vault.saveCredentials(saved.id, credentials);
      await vault.setActiveProfile(saved.id);
      final old = state;
      if (old is SignedIn) old.client.close();
      client.close();
      final fresh = await KomodoClient.create(saved, credentials);
      state = SignedIn(profile: saved, client: fresh, profiles: await vault.profiles());
      return version;
    } catch (e) {
      client.close();
      rethrow;
    }
  }

  /// Switches to another saved server.
  Future<void> switchTo(ServerProfile profile) async {
    final vault = ref.read(vaultProvider);
    final creds = await vault.credentials(profile.id);
    if (creds == null || (creds is JwtCredentials && creds.isExpired)) {
      throw const AuthException('Sign in to this server again', status: 401);
    }
    final old = state;
    if (old is SignedIn) old.client.close();
    await vault.setActiveProfile(profile.id);
    final client = await KomodoClient.create(profile, creds);
    state = SignedIn(profile: profile, client: client, profiles: await vault.profiles());
  }

  /// Updates a saved profile's settings, like its pinned certificate.
  Future<void> updateProfile(ServerProfile profile) async {
    final vault = ref.read(vaultProvider);
    await vault.upsertProfile(profile);
    final s = state;
    final profiles = await vault.profiles();
    if (s is SignedIn && s.profile.id == profile.id) {
      final creds = await vault.credentials(profile.id);
      if (creds != null) {
        s.client.close();
        state = SignedIn(profile: profile, client: await KomodoClient.create(profile, creds), profiles: profiles);
        return;
      }
    }
    state = switch (s) {
      SignedIn() => SignedIn(profile: s.profile, client: s.client, profiles: profiles),
      SignedOut() => SignedOut(profiles: profiles),
      SessionLoading() => s,
    };
  }

  /// Ends the session. With [forget], the server's saved credentials are
  /// deleted too.
  Future<void> signOut({bool forget = false, String? reason}) async {
    final vault = ref.read(vaultProvider);
    final s = state;
    if (s is SignedIn) {
      s.client.close();
      if (forget || s.profile.method == AuthMethod.password) {
        await vault.deleteCredentials(s.profile.id);
      }
    }
    await vault.setActiveProfile(null);
    state = SignedOut(profiles: await vault.profiles(), reason: reason);
  }

  Future<void> removeProfile(String id) async {
    final vault = ref.read(vaultProvider);
    final s = state;
    if (s is SignedIn && s.profile.id == id) s.client.close();
    await vault.removeProfile(id);
    final profiles = await vault.profiles();
    state = s is SignedIn && s.profile.id != id
        ? SignedIn(profile: s.profile, client: s.client, profiles: profiles)
        : SignedOut(profiles: profiles);
  }

  /// Called when Core refuses the credentials of the open session.
  void credentialsRefused(String message) {
    final s = state;
    if (s is! SignedIn) return;
    unawaited(signOut(reason: '${s.profile.name}: $message'));
  }
}

final sessionProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

/// The client of the open session. Only read this below the signed in shell.
final clientProvider = Provider<KomodoClient>((ref) {
  final s = ref.watch(sessionProvider);
  if (s is SignedIn) return s.client;
  throw StateError('No Komodo session');
});

final activeProfileProvider = Provider<ServerProfile?>((ref) {
  final s = ref.watch(sessionProvider);
  return s is SignedIn ? s.profile : null;
});

@visibleForTesting
String debugDescribe(SessionState s) => s.runtimeType.toString();
