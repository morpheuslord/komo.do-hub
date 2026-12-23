import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/signing.dart';

Uint8List hex(String h) =>
    Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

void main() {
  // RFC 8032, section 7.1, test 1.
  final seed = hex('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60');
  final pub = hex('d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a');

  test('public key is base64 SubjectPublicKeyInfo DER', () async {
    final signer = await RequestSigner.fromSeed(seed);
    final der = base64Decode(signer.publicKeySpki);
    expect(der.length, 44);
    expect(der.sublist(0, 12), [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00]);
    expect(der.sublist(12), pub);
  });

  test('signs the message format Komodo verifies', () async {
    final signer = await RequestSigner.fromSeed(seed);
    final body = utf8.encode('{}');
    final h = await signer.headers(
      base: Uri.parse('https://komodo.example.com'),
      method: 'POST',
      path: '/read/GetVersion',
      body: body,
    );
    expect(h['X-API-HOST'], 'komodo.example.com');
    expect(h['X-API-NONCE'], matches(RegExp(r'^[0-9a-f]{32}$')));
    final msg = RequestSigner.message(
      host: 'komodo.example.com',
      method: 'POST',
      path: '/read/GetVersion',
      timestampMs: int.parse(h['X-API-TIMESTAMP']!),
      nonce: h['X-API-NONCE']!,
      body: body,
    );
    expect(msg.split('\n').first, 'MOGH1-ED25519');
    expect(msg.split('\n').last, '44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a');
    final ok = await Ed25519().verify(
      utf8.encode(msg),
      signature: Signature(
        base64Decode(h['X-API-SIGNATURE']!),
        publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519),
      ),
    );
    expect(ok, isTrue);
  });

  test('matches the RFC 8032 signature for an empty message', () async {
    final pair = await Ed25519().newKeyPairFromSeed(seed);
    final sig = await Ed25519().sign(const [], keyPair: pair);
    expect(
      sig.bytes,
      hex(
        'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b',
      ),
    );
  });

  test('signed host keeps a non default port', () {
    expect(RequestSigner.signedHost(Uri.parse('http://10.0.0.5:9120')), '10.0.0.5:9120');
    expect(RequestSigner.signedHost(Uri.parse('https://k.example.com:443')), 'k.example.com');
    expect(RequestSigner.signedHost(Uri.parse('https://k.example.com/komodo')), 'k.example.com');
  });

  group('parsePrivateKey', () {
    test('reads PEM written by privateKeyPem', () {
      expect(parsePrivateKey(privateKeyPem(seed)), seed);
    });

    test('reads one line of base64 PKCS#8 as Komodo hands it out', () {
      final line = privateKeyPem(seed).split('\n').where((l) => !l.startsWith('-----')).join();
      expect(parsePrivateKey(line), seed);
    });

    test('reads a bare base64 seed', () {
      expect(parsePrivateKey(base64Encode(seed)), seed);
    });

    test('refuses other input', () {
      expect(() => parsePrivateKey('not a key'), throwsFormatException);
      expect(() => parsePrivateKey(base64Encode(List.filled(20, 1))), throwsFormatException);
      expect(
        () => parsePrivateKey('-----BEGIN ENCRYPTED PRIVATE KEY-----\nAAAA\n-----END ENCRYPTED PRIVATE KEY-----'),
        throwsFormatException,
      );
    });
  });
}
