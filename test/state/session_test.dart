import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/komodo_client.dart';
import 'package:komodo_hub/core/api/sockets.dart';
import 'package:komodo_hub/core/models/profile.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/state/session.dart';
import 'package:komodo_hub/state/settings.dart';

import '../support/fake_core.dart';

/// Staying signed in to saved servers, against a Core on localhost, for each
/// way to sign in.
void main() {
  late FakeCore core;
  late Vault vault;
  late ProviderContainer container;

  final past = DateTime.now().subtract(const Duration(hours: 1));

  void restart() {
    container.dispose();
    container = ProviderContainer(retry: (_, _) => null, overrides: [vaultProvider.overrideWithValue(vault)]);
  }

  setUp(() async {
    core = await FakeCore.start();
    vault = Vault(MemoryKeyValueStore());
    container = ProviderContainer(retry: (_, _) => null, overrides: [vaultProvider.overrideWithValue(vault)]);
  });

  tearDown(() async {
    container.dispose();
    await core.goDown();
  });

  ServerProfile profile(AuthMethod method, {String id = 'lab'}) => ServerProfile(
    id: id,
    name: id,
    address: Uri.parse('http://127.0.0.1:${core.port}'),
    method: method,
    allowInsecureHttp: true,
    username: method == AuthMethod.password ? 'cj' : null,
  );

  /// Working credentials. A password session comes with a live token.
  Credentials working(AuthMethod method) {
    switch (method) {
      case AuthMethod.apiKey:
        return const ApiKeyCredentials(key: 'K-1', secret: 'S-1');
      case AuthMethod.signingKey:
        return SigningKeyCredentials(seed: Uint8List.fromList(List.generate(32, (i) => i)));
      case AuthMethod.password:
        final jwt = FakeCore.token(DateTime.now().add(const Duration(hours: 1)), 0);
        core.tokens.add(jwt);
        return JwtCredentials(jwt: jwt, username: 'cj', password: 'correct horse');
    }
  }

  Future<ServerProfile> save(AuthMethod method, {String id = 'lab', bool active = true, Credentials? creds}) async {
    final p = profile(method, id: id);
    await vault.upsertProfile(p);
    await vault.saveCredentials(p.id, creds ?? working(method));
    if (active) await vault.setActiveProfile(p.id);
    return p;
  }

  SessionController controller() => container.read(sessionProvider.notifier);
  SessionState state() => container.read(sessionProvider);

  /// Lets the app start and gives the session it ends up with.
  Future<SessionState> start() async {
    container.read(sessionProvider);
    for (var i = 0; i < 100 && state() is SessionLoading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return state();
  }

  Future<KomodoClient> startSignedIn() async => (await start() as SignedIn).client;

  /// Makes Core stop accepting what is saved: every session it handed out, or
  /// the key itself.
  void revoke(AuthMethod method) {
    switch (method) {
      case AuthMethod.apiKey:
        core.apiKeys.clear();
      case AuthMethod.signingKey:
        core.acceptSignatures = false;
      case AuthMethod.password:
        core.tokens.clear();
        core.account = ('cj', 'changed');
    }
  }

  for (final method in AuthMethod.values) {
    group(method.label, () {
      test('opens the saved server when the app starts', () async {
        await save(method);
        final client = await startSignedIn();
        await client.read('ListServers');
        expect(state(), isA<SignedIn>());
        expect(core.refused, 0);
      });

      test('signs in with a tap after signing out', () async {
        final p = await save(method);
        await startSignedIn();
        await controller().signOut();
        expect(state(), isA<SignedOut>());
        restart();
        expect(await start(), isA<SignedOut>());
        expect(await controller().switchTo(p), isNull);
        await (state() as SignedIn).client.read('ListServers');
        expect(core.logins, method == AuthMethod.password ? 1 : 0);
      });

      test('one refused request does not end the session', () async {
        await save(method);
        final client = await startSignedIn();
        core.refuseNext = 1;
        await client.read('ListServers');
        expect(state(), isA<SignedIn>());
        expect(core.logins, 0);
      });

      test('a network drop keeps the session, which works again after it', () async {
        final p = await save(method);
        final client = await startSignedIn();
        await core.goDown();
        await expectLater(client.read('ListServers'), throwsA(isA<NetworkException>()));
        expect(state(), isA<SignedIn>());

        // The same after closing the app, and when opening the server by hand.
        restart();
        final reopened = await startSignedIn();
        await expectLater(reopened.read('ListServers'), throwsA(isA<NetworkException>()));
        await controller().signOut();
        await expectLater(controller().switchTo(p), throwsA(isA<NetworkException>()));
        expect(await vault.credentials(p.id), isNotNull);

        await core.comeBack();
        expect(await controller().switchTo(p), isNull);
        await (state() as SignedIn).client.read('ListServers');
      });

      test('a real refusal asks once, filled in, and keeps what is saved', () async {
        final p = await save(method);
        final client = await startSignedIn();
        revoke(method);
        await expectLater(
          Future.wait([for (var i = 0; i < 4; i++) client.read('ListServers')]),
          throwsA(isA<AuthException>()),
        );
        final request = (state() as SignedOut).request!;
        expect(request.profile.id, p.id);
        expect(request.saved, isNotNull);
        expect(core.logins, method == AuthMethod.password ? 1 : 0);
        expect(await vault.credentials(p.id), isNotNull);

        // Nothing is tried again until the person asks for it.
        final asked = core.paths.length;
        restart();
        expect(await start(), isA<SignedOut>());
        expect(core.paths, hasLength(asked));
        expect(await controller().switchTo(p), isNotNull);
      });

      test('removing the server deletes its credentials', () async {
        final p = await save(method);
        await startSignedIn();
        await controller().removeProfile(p.id);
        expect(await vault.credentials(p.id), isNull);
        expect((state() as SignedOut).request, isNull);
      });
    });
  }

  group('password sessions', () {
    JwtCredentials expired({String? password = 'correct horse'}) =>
        JwtCredentials(jwt: FakeCore.token(past, 0), username: 'cj', password: password);

    test('an expired session is renewed once for a whole screen of requests', () async {
      final p = await save(AuthMethod.password, creds: expired());
      final client = await startSignedIn();
      await Future.wait([for (var i = 0; i < 8; i++) client.read('ListServers')]);
      expect(core.logins, 1);
      expect(core.refused, 0);
      final saved = await vault.credentials(p.id) as JwtCredentials;
      expect(core.tokens, contains(saved.jwt));
      expect(saved.password, 'correct horse');
    });

    test('a session ended on Core is renewed and the request repeated', () async {
      await save(AuthMethod.password);
      final client = await startSignedIn();
      core.tokens.clear();
      await Future.wait([
        for (var i = 0; i < 4; i++) client.execute('DeployStack', {'stack': '$i'}),
      ]);
      expect(core.logins, 1);
      expect((state() as SignedIn).client, same(client));
    });

    test('losing the network while signing in again keeps the session', () async {
      await save(AuthMethod.password, creds: expired());
      final client = await startSignedIn();
      await core.goDown();
      await expectLater(client.read('ListServers'), throwsA(isA<NetworkException>()));
      expect(state(), isA<SignedIn>());
      await core.comeBack();
      await client.read('ListServers');
      expect(core.logins, 1);
    });

    test('a phone clock that runs ahead does not sign in for every request', () async {
      core.tokenExpiry = past;
      await save(AuthMethod.password, creds: expired());
      final client = await startSignedIn();
      for (var i = 0; i < 3; i++) {
        await client.read('ListServers');
      }
      expect(core.logins, 1);
    });

    test('a rate limited sign-in is not repeated right away', () async {
      core.loginStatus = 429;
      await save(AuthMethod.password, creds: expired());
      final client = await startSignedIn();
      for (var i = 0; i < 3; i++) {
        await expectLater(client.read('ListServers'), throwsA(isA<ServerException>()));
      }
      expect(core.logins, 1);
      expect(state(), isA<SignedIn>());
    });

    test('a server saved without its password asks for it once', () async {
      final p = await save(AuthMethod.password, creds: expired(password: null));
      final client = await startSignedIn();
      await expectLater(client.read('ListServers'), throwsA(isA<AuthException>()));
      final request = (state() as SignedOut).request!;
      expect(request.profile.username, 'cj');
      expect(core.logins, 0);

      final jwt = FakeCore.token(DateTime.now().add(const Duration(hours: 1)), 9);
      core.tokens.add(jwt);
      await controller().connect(p, JwtCredentials(jwt: jwt, username: 'cj', password: 'correct horse'));
      core.tokens.clear();
      await (state() as SignedIn).client.read('ListServers');
      expect(core.logins, 1);
    });

    test('an account with a one-time code asks only for the code', () async {
      final p = await save(AuthMethod.password, creds: expired());
      core.secondFactor = 'Totp';
      final request = await controller().switchTo(p);
      expect(request!.login, isNotNull);
      final result = await request.login!.completeTotp('123 456');
      expect(result, isNotNull);
      request.login!.dispose();
      expect(core.logins, 1);
    });

    test('a server removed while signing in again stays removed', () async {
      final p = await save(AuthMethod.password, creds: expired());
      final client = await startSignedIn();
      core.holdLogins = Completer();
      final read = expectLater(client.read('ListServers'), throwsA(isA<KomodoException>()));
      while (core.logins == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await controller().removeProfile(p.id);
      core.holdLogins!.complete();
      await read;
      expect(await vault.credentials(p.id), isNull);
    });

    test('live updates sign in again when the session ended', () async {
      await save(AuthMethod.password);
      final client = await startSignedIn();
      core.tokens.clear();
      final socket = UpdateSocket(client);
      final live = socket.status.firstWhere((s) => s == SocketStatus.live);
      socket.start();
      await live.timeout(const Duration(seconds: 5));
      expect(core.logins, 1);
      await socket.close();
    });
  });

  test("a phone clock Core doesn't accept is not taken for a refused signing key", () async {
    await save(AuthMethod.signingKey);
    final client = await startSignedIn();
    core
      ..acceptSignatures = false
      ..refusal = 'Signed at a time too far from the clock of this server: X-API-TIMESTAMP is 90000ms from it';
    await expectLater(
      client.read('ListServers'),
      throwsA(isA<ServerException>().having((e) => e.message, 'message', contains('date and time'))),
    );
    expect(state(), isA<SignedIn>());
  });

  test('a server that needs the person leaves the open session alone', () async {
    await save(AuthMethod.apiKey);
    final other = await save(
      AuthMethod.apiKey,
      id: 'other',
      active: false,
      creds: const ApiKeyCredentials(key: 'gone', secret: 'x'),
    );
    final client = await startSignedIn();
    expect(await controller().switchTo(other), isNotNull);
    expect((state() as SignedIn).client, same(client));
    await client.read('ListServers');
  });

  test('credentials never show their secrets as text', () {
    const c = JwtCredentials(jwt: 'token', username: 'cj', password: 'correct horse');
    expect('$c', isNot(contains('correct horse')));
    expect('$c', isNot(contains('token')));
  });
}
