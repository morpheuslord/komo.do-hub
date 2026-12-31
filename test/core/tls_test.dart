import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/api/credentials.dart';
import 'package:komodo_hub/core/api/komodo_client.dart';
import 'package:komodo_hub/core/api/transport.dart';
import 'package:komodo_hub/core/api/ws_connect.dart';
import 'package:komodo_hub/core/models/profile.dart';

/// Pinning against real TLS servers. The certificates are made here with
/// openssl, so no key is kept in the repository.
void main() {
  late Directory dir;
  late HttpServer server;
  var requests = 0;

  Future<void> openssl(List<String> args) async {
    final r = await Process.run('openssl', args, workingDirectory: dir.path);
    if (r.exitCode != 0) fail('openssl ${args.first}: ${r.stderr}');
  }

  /// A self-signed certificate `<name>.pem` for 127.0.0.1.
  Future<void> selfSigned(String name) => openssl([
    'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-days', '2', //
    '-keyout', '$name.key', '-out', '$name.pem', '-subj', '/CN=$name', '-addext', 'subjectAltName=IP:127.0.0.1',
  ]);

  Future<void> serve(String chain, String key) async {
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain('${dir.path}/$chain')
        ..usePrivateKey('${dir.path}/$key'),
    );
    server.listen((req) async {
      requests++;
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'version': '2.4.0'}));
      await req.response.close();
    }, onError: (_) {});
  }

  setUp(() async {
    requests = 0;
    dir = await Directory.systemTemp.createTemp('tls');
  });
  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  KomodoClient client(String? pin) => KomodoClient(
    profile: ServerProfile(
      id: 'p',
      name: 'test',
      address: Uri.parse('https://127.0.0.1:${server.port}'),
      method: AuthMethod.apiKey,
      pinnedCertSha256: pin,
    ),
    credentials: const ApiKeyCredentials(key: 'k', secret: 's'),
  );

  Future<CertificateInfo> probe() => probeCertificate('127.0.0.1', server.port);

  test('a certificate nobody vouches for is refused before anything is sent, until it is pinned', () async {
    await selfSigned('a');
    await serve('a.pem', 'a.key');
    await expectLater(client(null).version(), throwsA(isA<UntrustedCertificateException>()));
    expect(requests, 0);
    final cert = await probe();
    expect(cert.trusted, isFalse);
    expect(await client(cert.sha256).version(), '2.4.0');
    expect(await client(cert.sha256.toUpperCase()).version(), '2.4.0');
  });

  test('another certificate than the pinned one is reported as a change', () async {
    await selfSigned('a');
    await selfSigned('b');
    await serve('a.pem', 'a.key');
    final pin = (await probe()).sha256;
    await server.close(force: true);
    await serve('b.pem', 'b.key');
    await expectLater(client(pin).version(), throwsA(isA<PinMismatchException>()));
    await expectLater(
      connectWebSocket(Uri.parse('https://127.0.0.1:${server.port}'), '/ws', pinnedSha256: pin),
      throwsA(isA<PinMismatchException>()),
    );
    expect(requests, 0);
  });

  test('a pin leaves the authorities no say', () {
    // An authority Android trusts can't be had in a test. What decides it is
    // the context: without roots, every certificate but the pinned one fails.
    expect(trustContext('ab'), isNot(same(SecurityContext.defaultContext)));
  });

  group('a private authority', () {
    setUp(() async {
      await openssl([
        'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-days', '2', //
        '-keyout', 'ca.key', '-out', 'ca.pem', '-subj', '/CN=Home CA',
      ]);
      for (final name in ['one', 'two']) {
        await openssl([
          'req', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', //
          '-keyout', '$name.key', '-out', '$name.csr', '-subj', '/CN=$name',
        ]);
        await File('${dir.path}/$name.ext').writeAsString('subjectAltName=IP:127.0.0.1\n');
        await openssl([
          'x509', '-req', '-in', '$name.csr', '-CA', 'ca.pem', '-CAkey', 'ca.key', '-CAcreateserial', //
          '-days', '2', '-out', '$name.crt', '-extfile', '$name.ext',
        ]);
        await File('${dir.path}/$name.pem').writeAsString(
          await File('${dir.path}/$name.crt').readAsString() + await File('${dir.path}/ca.pem').readAsString(),
        );
      }
    });

    test('is not what gets pinned: only the server’s own certificate is', () async {
      await serve('one.pem', 'one.key');
      final cert = await probe();
      expect(cert.subject, contains('one'));
      expect(await client(cert.sha256).version(), '2.4.0');
      // Another certificate of the same authority is another certificate.
      await server.close(force: true);
      await serve('two.pem', 'two.key');
      await expectLater(client(cert.sha256).version(), throwsA(isA<PinMismatchException>()));
      expect(requests, 1);
    });
  });
}
