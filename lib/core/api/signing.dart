import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';

/// DER prefix of an Ed25519 private key in PKCS#8 (RFC 8410), followed by
/// the 32 byte seed.
const _pkcs8Prefix = [0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20];

/// DER prefix of an Ed25519 public key in SubjectPublicKeyInfo, followed by
/// the 32 byte key.
const _spkiPrefix = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];

/// Signs Komodo API requests with an Ed25519 key, as Core verifies them
/// (`MOGH1-ED25519`). Core accepts these for a signing key that isn't
/// enrolled for post-quantum signatures.
class RequestSigner {
  RequestSigner._(this._keyPair, this.publicKeySpki);

  final SimpleKeyPair _keyPair;

  /// The public key as base64 SubjectPublicKeyInfo DER: the form Komodo
  /// lists keys in and accepts when one is added.
  final String publicKeySpki;

  static final _ed25519 = Ed25519();

  static Future<RequestSigner> fromSeed(Uint8List seed) async {
    final pair = await _ed25519.newKeyPairFromSeed(seed);
    final pub = await pair.extractPublicKey();
    return RequestSigner._(pair, base64Encode([..._spkiPrefix, ...pub.bytes]));
  }

  /// A new random 32 byte seed from the platform's secure random source.
  static Uint8List generateSeed() {
    final r = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => r.nextInt(256)));
  }

  /// The host a request is signed for: the host of the address, with the
  /// port when the address names one.
  static String signedHost(Uri base) {
    final defaultPort = base.scheme == 'https' ? 443 : 80;
    final host = base.host.contains(':') ? '[${base.host}]' : base.host;
    if (base.hasPort && base.port != defaultPort) return '$host:${base.port}';
    return host;
  }

  /// The message Core expects to be signed, as in Komodo's docs.
  static String message({
    required String host,
    required String method,
    required String path,
    required int timestampMs,
    required String nonce,
    required List<int> body,
  }) {
    final bodyHash = sha256.convert(body).toString();
    return 'MOGH1-ED25519\n$host\n$method\n$path\n$timestampMs\n$nonce\n$bodyHash';
  }

  /// Headers that authenticate one request. Sign right before sending: Core
  /// accepts the timestamp for about 10 seconds and each nonce once.
  Future<Map<String, String>> headers({
    required Uri base,
    required String method,
    required String path,
    required List<int> body,
  }) async {
    final host = signedHost(base);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final nonce = _nonce();
    final msg = message(host: host, method: method, path: path, timestampMs: ts, nonce: nonce, body: body);
    final sig = await _ed25519.sign(utf8.encode(msg), keyPair: _keyPair);
    return {
      'X-API-PUBLIC-KEY': publicKeySpki,
      'X-API-HOST': host,
      'X-API-TIMESTAMP': '$ts',
      'X-API-NONCE': nonce,
      'X-API-SIGNATURE': base64Encode(sig.bytes),
    };
  }

  static String _nonce() {
    final r = Random.secure();
    return List<int>.generate(16, (_) => r.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// Reads an Ed25519 private key as Komodo hands it out (one line of base64
/// PKCS#8 DER), as a PEM file, or as a bare base64 32 byte seed.
Uint8List parsePrivateKey(String input) {
  var text = input.trim();
  if (text.startsWith('file:')) {
    throw const FormatException('Paste the key itself, not a file path');
  }
  if (text.contains('-----BEGIN')) {
    if (text.contains('ENCRYPTED')) {
      throw const FormatException('Encrypted keys are not supported, export it without a passphrase');
    }
    text = text
        .split('\n')
        .where((l) => !l.startsWith('-----'))
        .join()
        .replaceAll(RegExp(r'\s'), '');
  } else {
    text = text.replaceAll(RegExp(r'\s'), '');
  }
  late final Uint8List bytes;
  try {
    bytes = base64Decode(base64.normalize(text));
  } on FormatException {
    throw const FormatException("This doesn't look like a base64 or PEM key");
  }
  if (bytes.length == 32) return bytes;
  if (bytes.length == 48 && _startsWith(bytes, _pkcs8Prefix)) {
    return Uint8List.fromList(bytes.sublist(16));
  }
  // PKCS#8 v2 with the public key attached: find the OCTET STRING of the seed.
  for (var i = 0; i + 34 <= bytes.length; i++) {
    if (bytes[i] == 0x04 && bytes[i + 1] == 0x22 && bytes[i + 2] == 0x04 && bytes[i + 3] == 0x20 && i + 36 <= bytes.length) {
      return Uint8List.fromList(bytes.sublist(i + 4, i + 36));
    }
  }
  throw const FormatException('Not an Ed25519 private key');
}

/// The seed as a PKCS#8 PEM file, for backing a key up elsewhere.
String privateKeyPem(Uint8List seed) {
  final der = base64Encode([..._pkcs8Prefix, ...seed]);
  final lines = <String>[];
  for (var i = 0; i < der.length; i += 64) {
    lines.add(der.substring(i, min(i + 64, der.length)));
  }
  return '-----BEGIN PRIVATE KEY-----\n${lines.join('\n')}\n-----END PRIVATE KEY-----';
}

bool _startsWith(List<int> data, List<int> prefix) {
  if (data.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (data[i] != prefix[i]) return false;
  }
  return true;
}
