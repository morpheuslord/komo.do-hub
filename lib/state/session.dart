import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_exception.dart';
import '../core/api/auth_api.dart';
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
  const SignedOut({this.profiles = const [], this.request});
  final List<ServerProfile> profiles;

  /// What is needed from the person, when they didn't choose to sign out.
  final SignInRequest? request;
}

/// A saved server that only the person can sign in to again: Core refused
/// what is saved, or wants a one-time code.
class SignInRequest {
  const SignInRequest({required this.profile, required this.message, this.saved, this.login});

  final ServerProfile profile;

  /// Why the app couldn't do it by itself.
  final String message;

  /// The saved credentials, to fill in what the person needn't type again.
  final Credentials? saved;

  /// A login Core accepted the saved password for, waiting for its code.
  final LocalLogin? login;
}

final class SignedIn extends SessionState {
  const SignedIn({required this.profile, required this.client, required this.profiles});
  final ServerProfile profile;
  final KomodoClient client;
  final List<ServerProfile> profiles;
}

/// Opens and ends sessions, and keeps the open one signed in.
///
/// Saved credentials are deleted only with their server. A network problem
/// never ends a session: it says nothing about the credentials, so screens
/// show the error and carry on when Core is back.
class SessionController extends Notifier<SessionState> implements CredentialKeeper {
  /// Why a client needs the person, set when renewing its credentials failed.
  final _requests = Expando<SignInRequest>();

  /// Logins Core answered with an error other than a refusal, by server id.
  /// They aren't repeated for a while, since Core limits sign-ins.
  final _loginErrors = <String, (DateTime, KomodoException)>{};
  static const _loginPause = Duration(seconds: 15);

  @override
  SessionState build() {
    // The state can't be read any more while the provider is disposed.
    KomodoClient? open;
    listenSelf((_, next) => open = next is SignedIn ? next.client : null);
    ref.onDispose(() => open?.close());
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
      state = SignedOut(profiles: profiles, request: _incomplete(active));
      return;
    }
    // Credentials are only kept after a successful connection, so open the
    // session right away. A session that ran out is renewed by the first
    // request, and screens report any network problem and try again.
    final client = await KomodoClient.create(active, creds, keeper: this);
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
      _loginErrors.remove(saved.id);
      final fresh = await KomodoClient.create(saved, credentials, keeper: this);
      state = SignedIn(profile: saved, client: fresh, profiles: await vault.profiles());
      return version;
    } catch (e) {
      client.close();
      rethrow;
    }
  }

  /// Checks changed details of a saved server against Komodo Core and, only
  /// if they work, replaces what is saved. The open server is opened again
  /// with them; another one stays as it is, saved and not open.
  Future<String> saveEdited(ServerProfile profile, Credentials credentials) async {
    final client = await KomodoClient.create(profile, credentials);
    final String version;
    try {
      version = await client.version();
      await client.user();
    } finally {
      client.close();
    }
    final saved = profile.copyWith(lastVersion: version);
    await ref.read(vaultProvider).saveCredentials(saved.id, credentials);
    _loginErrors.remove(saved.id);
    await updateProfile(saved);
    return version;
  }

  /// Signs in to a saved server with its saved credentials and makes it the
  /// active one.
  ///
  /// Returns null when it worked, or what is needed from the person. Throws a
  /// [KomodoException] when Core can't be reached. Until it worked, the
  /// session that was open stays open.
  Future<SignInRequest?> switchTo(ServerProfile profile) async {
    final vault = ref.read(vaultProvider);
    final creds = await vault.credentials(profile.id);
    if (creds == null) return _incomplete(profile);
    _loginErrors.remove(profile.id);
    final client = await KomodoClient.create(profile, creds, keeper: this);
    try {
      await client.user();
    } on UntrustedCertificateException {
      // The screens offer to review the certificate of the open server.
    } on PinMismatchException {
      // Same.
    } on AuthException {
      client.close();
      final request = _requests[client];
      if (request == null) rethrow;
      return request;
    } catch (_) {
      client.close();
      rethrow;
    }
    await vault.setActiveProfile(profile.id);
    final profiles = await vault.profiles();
    final old = state;
    if (old is SignedIn) old.client.close();
    state = SignedIn(profile: profile, client: client, profiles: profiles);
    return null;
  }

  SignInRequest _incomplete(ServerProfile profile) =>
      SignInRequest(profile: profile, message: 'No sign-in is saved for ${profile.name} yet');

  @override
  Future<Credentials> renew(KomodoClient client, Credentials used, AuthException? refusal) async {
    final profile = client.profile;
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
    switch (used) {
      case JwtCredentials():
        return _logInAgain(client, used);
      case ApiKeyCredentials():
        throw _needsPerson(client, used, '${profile.name} refused the saved API key: ${refusal?.message}');
      case SigningKeyCredentials():
        final message = refusal?.message ?? '';
        // Neither of these is about the key, and Core says so.
        if (message.startsWith('Signed at a time')) {
          throw ServerException(
            "This phone's clock is too far from Komodo Core's. Turn on automatic date and time",
            status: refusal!.status,
          );
        }
        if (message.startsWith('Signed for a host')) throw ServerException(message, status: refusal!.status);
        throw _needsPerson(client, used, '${profile.name} refused this phone\'s signing key: $message');
    }
  }

  /// Starts a new session with the saved username and password.
  Future<Credentials> _logInAgain(KomodoClient client, JwtCredentials used) async {
    final profile = client.profile;
    if (!used.canSignIn) {
      throw _needsPerson(
        client,
        used,
        'Your session ended. Enter your password once more, and the app signs you in by itself from then on',
      );
    }
    final failed = _loginErrors[profile.id];
    if (failed != null && DateTime.now().isBefore(failed.$1.add(_loginPause))) throw failed.$2;

    final login = LocalLogin(profile);
    var keepLogin = false;
    try {
      switch (await login.login(used.username, used.password!)) {
        case LoginSuccess(:final jwt):
          final fresh = used.withToken(jwt);
          try {
            await client.check(fresh);
          } on AuthException catch (e) {
            throw _needsPerson(client, used, '${profile.name} refused the new session: ${e.message}');
          }
          final vault = ref.read(vaultProvider);
          final now = await vault.credentials(profile.id);
          // Signed out, removed or signed in anew while this was running.
          if (now is! JwtCredentials || now.jwt != used.jwt || now.password != used.password) {
            throw const ClientException('This session was closed');
          }
          await vault.saveCredentials(profile.id, fresh);
          _loginErrors.remove(profile.id);
          return fresh;
        case LoginNeedsTotp():
          keepLogin = true;
          throw _needsPerson(client, used, 'Your session ended. Enter a new code to sign in again', login: login);
        case LoginNeedsPasskey():
          throw _needsPerson(
            client,
            used,
            'This account now confirms sign-ins with a passkey, which the app can’t do. '
            'Use an API key or a signing key instead',
          );
      }
    } on AuthException catch (e) {
      if (_requests[client] != null) rethrow;
      throw _needsPerson(client, used, '${profile.name} refused the saved sign-in: ${e.message}');
    } on ServerException catch (e) {
      _loginErrors[profile.id] = (DateTime.now(), e);
      rethrow;
    } finally {
      if (!keepLogin) login.dispose();
    }
  }

  /// Records what [client] needs from the person, and ends the session when
  /// it is the open one. The credentials stay saved: Core also refuses good
  /// ones, for example from an address outside the user's whitelist.
  AuthException _needsPerson(KomodoClient client, Credentials saved, String message, {LocalLogin? login}) {
    final request = SignInRequest(profile: client.profile, message: message, saved: saved, login: login);
    _requests[client] = request;
    final s = state;
    if (s is SignedIn && identical(s.client, client)) {
      client.close();
      // So the next start doesn't repeat a refused sign-in by itself.
      unawaited(ref.read(vaultProvider).setActiveProfile(null));
      state = SignedOut(profiles: s.profiles, request: request);
    }
    return AuthException(message, status: 401);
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
        state = SignedIn(
          profile: profile,
          client: await KomodoClient.create(profile, creds, keeper: this),
          profiles: profiles,
        );
        return;
      }
    }
    state = switch (s) {
      SignedIn() => SignedIn(profile: s.profile, client: s.client, profiles: profiles),
      SignedOut(:final request) => SignedOut(profiles: profiles, request: request),
      SessionLoading() => s,
    };
  }

  /// Ends the session. The credentials stay saved for the next time, except
  /// for the token of a password session.
  Future<void> signOut() async {
    final vault = ref.read(vaultProvider);
    final s = state;
    if (s is SignedIn) {
      s.client.close();
      final creds = await vault.credentials(s.profile.id);
      if (creds is JwtCredentials) await vault.saveCredentials(s.profile.id, creds.withToken(''));
    }
    await vault.setActiveProfile(null);
    state = SignedOut(profiles: await vault.profiles());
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
