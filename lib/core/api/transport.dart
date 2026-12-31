import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import 'api_exception.dart';

/// Details of a server certificate, shown to a person before they choose to
/// trust it.
class CertificateInfo {
  const CertificateInfo({
    required this.sha256,
    required this.subject,
    required this.issuer,
    required this.validFrom,
    required this.validUntil,
    this.trusted = false,
  });

  /// Lowercase hex SHA-256 of the DER certificate.
  final String sha256;
  final String subject;
  final String issuer;
  final DateTime validFrom;
  final DateTime validUntil;

  /// Android's own authorities vouch for it, so it needs no pin.
  final bool trusted;

  bool get isExpired => DateTime.now().isAfter(validUntil);

  /// The fingerprint grouped in pairs, easier to compare by eye.
  String get displayFingerprint {
    final b = StringBuffer();
    for (var i = 0; i < sha256.length; i += 2) {
      if (i > 0) b.write(i % 32 == 0 ? '\n' : ':');
      b.write(sha256.substring(i, i + 2).toUpperCase());
    }
    return b.toString();
  }
}

String certFingerprint(X509Certificate cert) => sha256.convert(cert.der).toString();

/// Builds the [HttpClient] used for every request to one Komodo Core.
///
/// Without a pin, certificates go through Android's system trust store. With
/// one, only the certificate the person pinned for this server is accepted,
/// and no authority counts. Redirects are never followed by callers, so
/// credentials are never sent to another address.
HttpClient buildHttpClient({String? pinnedSha256, Duration connectTimeout = const Duration(seconds: 10)}) {
  final client = HttpClient(context: trustContext(pinnedSha256))
    ..connectionTimeout = connectTimeout
    ..idleTimeout = const Duration(seconds: 20)
    ..autoUncompress = true
    ..userAgent = 'RackHub-Android';
  client.badCertificateCallback = (cert, host, port) => matchesPin(cert, pinnedSha256);
  return client;
}

/// Who may vouch for a server: Android's authorities, or nobody once the
/// person pinned a certificate, so that every other one is refused.
SecurityContext trustContext(String? pinnedSha256) => SecurityContext(withTrustedRoots: pinnedSha256 == null);

bool matchesPin(X509Certificate cert, String? pinnedSha256) =>
    pinnedSha256 != null && certFingerprint(cert) == pinnedSha256.toLowerCase();

/// Reads an answer of at most [max] bytes as text.
Future<String> readBody(Stream<List<int>> body, {int max = 32 * 1024 * 1024}) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in body) {
    bytes.add(chunk);
    if (bytes.length > max) throw const ProtocolException('The answer from Komodo Core was too large');
  }
  return utf8.decode(bytes.takeBytes(), allowMalformed: true);
}

/// Splits [text] into lines like [LineSplitter], but passes on a line that
/// reaches [max] characters in pieces, so output without line ends can't
/// pile up in memory.
Stream<String> boundedLines(Stream<String> text, {int max = 16 * 1024}) async* {
  var rest = '';
  await for (final chunk in text) {
    final parts = (rest + chunk).split('\n');
    rest = parts.removeLast();
    for (final line in parts) {
      yield* Stream.fromIterable(_pieces(line.endsWith('\r') ? line.substring(0, line.length - 1) : line, max));
    }
    while (rest.length > max) {
      yield rest.substring(0, max);
      rest = rest.substring(max);
    }
  }
  if (rest.isNotEmpty) yield rest;
}

Iterable<String> _pieces(String line, int max) sync* {
  if (line.length <= max) {
    yield line;
    return;
  }
  for (var i = 0; i < line.length; i += max) {
    yield line.substring(i, i + max > line.length ? line.length : i + max);
  }
}

/// Connects once to read the certificate a server presents, without sending
/// anything. Used when Android doesn't trust the certificate, so the person
/// can compare its fingerprint and decide.
Future<CertificateInfo> probeCertificate(String host, int port) async {
  X509Certificate? seen;
  X509Certificate? own;
  SecureSocket? socket;
  try {
    socket = await SecureSocket.connect(
      host,
      port,
      timeout: const Duration(seconds: 10),
      onBadCertificate: (cert) {
        seen = cert;
        return true;
      },
    );
    own = socket.peerCertificate;
  } on SocketException catch (e) {
    throw NetworkException(e.message.isEmpty ? 'Connection failed' : e.message);
  } on HandshakeException catch (e) {
    throw NetworkException('TLS handshake failed: ${e.message}');
  } finally {
    await socket?.close();
  }
  final cert = seen ?? own;
  if (cert == null) throw const NetworkException('The server sent no certificate');
  return CertificateInfo(
    sha256: certFingerprint(cert),
    subject: cert.subject,
    issuer: cert.issuer,
    validFrom: cert.startValidity,
    validUntil: cert.endValidity,
    trusted: seen == null,
  );
}

/// Maps low level IO errors to [KomodoException]s. [product] names what the
/// app was talking to.
///
/// With [pinnedSha256] a certificate that is refused is a change, not a first
/// meeting.
KomodoException mapIoError(Object error, Uri uri, {String product = 'Komodo Core', String? pinnedSha256}) {
  final short = product == 'Komodo Core' ? 'Komodo' : product;
  return switch (error) {
    KomodoException() => error,
    TimeoutException() => NetworkException('$product took too long to answer', timedOut: true, product: short),
    TlsException() when pinnedSha256 != null && _isTrustFailure(error) => PinMismatchException(
      '${uri.host} sent another certificate than the one you trusted. Nothing was sent to it. '
      'Check on your server that it was changed before you trust the new one',
      pinned: pinnedSha256,
      host: uri.host,
      port: uri.hasPort ? uri.port : 443,
    ),
    TlsException() when _isTrustFailure(error) => UntrustedCertificateException(
      "Android doesn't trust the certificate of ${uri.host}",
      host: uri.host,
      port: uri.hasPort ? uri.port : 443,
    ),
    HandshakeException(:final message) => NetworkException('TLS handshake failed: $message', product: short),
    TlsException(:final message) => NetworkException('TLS error: $message', product: short),
    SocketException(:final message, :final osError) => NetworkException(
      _socketMessage(message, osError, uri, product),
      product: short,
    ),
    HttpException(:final message) => NetworkException(message, product: short),
    // Never the error itself: Dart puts the text it couldn't use in it, and
    // that can be a key with a stray character.
    FormatException() || ArgumentError() => const ClientException(
      'Something you entered has characters that can’t be sent. Check the key, the secret or the address',
    ),
    _ => NetworkException('The request failed', product: short),
  };
}

/// The message only says that the handshake failed; the reason is in the
/// system's part of the error.
bool _isTrustFailure(TlsException error) {
  final m = '${error.message} ${error.osError?.message}'.toUpperCase();
  return m.contains('CERTIFICATE_VERIFY_FAILED') || m.contains('UNABLE TO GET LOCAL ISSUER') || m.contains('SELF');
}

String _socketMessage(String message, OSError? os, Uri uri, String product) {
  final code = os?.errorCode;
  final text = '${os?.message ?? ''} $message'.toLowerCase();
  if (text.contains('failed host lookup') || text.contains('no address associated')) {
    return "Couldn't find ${uri.host}. Check the address and your network";
  }
  if (code == 111 || text.contains('refused')) {
    return '${uri.host} refused the connection. Is $product running on this port?';
  }
  if (code == 101 || text.contains('unreachable')) return 'No route to ${uri.host}. Check your network or VPN';
  if (text.contains('timed out')) return 'Connecting to ${uri.host} timed out';
  return message.isEmpty ? 'Connection to ${uri.host} failed' : message;
}
