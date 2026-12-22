import 'dart:async';
import 'dart:io';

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
  });

  /// Lowercase hex SHA-256 of the DER certificate.
  final String sha256;
  final String subject;
  final String issuer;
  final DateTime validFrom;
  final DateTime validUntil;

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
/// Certificates go through Android's system trust store. A certificate that
/// is not trusted there is accepted only when its SHA-256 matches the one the
/// person pinned for this server. Redirects are never followed by callers,
/// so credentials are never sent to another address.
HttpClient buildHttpClient({String? pinnedSha256, Duration connectTimeout = const Duration(seconds: 10)}) {
  final client = HttpClient(context: SecurityContext(withTrustedRoots: true))
    ..connectionTimeout = connectTimeout
    ..idleTimeout = const Duration(seconds: 20)
    ..autoUncompress = true
    ..userAgent = 'KomodoHub-Android';
  client.badCertificateCallback = (cert, host, port) {
    if (pinnedSha256 == null) return false;
    return certFingerprint(cert) == pinnedSha256.toLowerCase();
  };
  return client;
}

/// Connects once to read the certificate a server presents, without sending
/// anything. Used when Android doesn't trust the certificate, so the person
/// can compare its fingerprint and decide.
Future<CertificateInfo> probeCertificate(String host, int port) async {
  X509Certificate? seen;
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
    seen ??= socket.peerCertificate;
  } on SocketException catch (e) {
    throw NetworkException(e.message.isEmpty ? 'Connection failed' : e.message);
  } on HandshakeException catch (e) {
    throw NetworkException('TLS handshake failed: ${e.message}');
  } finally {
    await socket?.close();
  }
  final cert = seen;
  if (cert == null) throw const NetworkException('The server sent no certificate');
  return CertificateInfo(
    sha256: certFingerprint(cert),
    subject: cert.subject,
    issuer: cert.issuer,
    validFrom: cert.startValidity,
    validUntil: cert.endValidity,
  );
}

/// Maps low level IO errors to [KomodoException]s.
KomodoException mapIoError(Object error, Uri uri) {
  return switch (error) {
    KomodoException() => error,
    TimeoutException() => const NetworkException('Komodo Core took too long to answer', timedOut: true),
    HandshakeException(:final message) when _isTrustFailure(message) => UntrustedCertificateException(
      "Android doesn't trust the certificate of ${uri.host}",
      host: uri.host,
      port: uri.hasPort ? uri.port : 443,
    ),
    HandshakeException(:final message) => NetworkException('TLS handshake failed: $message'),
    TlsException(:final message) => NetworkException('TLS error: $message'),
    SocketException(:final message, :final osError) => NetworkException(_socketMessage(message, osError, uri)),
    HttpException(:final message) => NetworkException(message),
    _ => NetworkException('$error'),
  };
}

bool _isTrustFailure(String message) {
  final m = message.toUpperCase();
  return m.contains('CERTIFICATE_VERIFY_FAILED') || m.contains('UNABLE TO GET LOCAL ISSUER') || m.contains('SELF');
}

String _socketMessage(String message, OSError? os, Uri uri) {
  final code = os?.errorCode;
  final text = '${os?.message ?? ''} $message'.toLowerCase();
  if (text.contains('failed host lookup') || text.contains('no address associated')) {
    return "Couldn't find ${uri.host}. Check the address and your network";
  }
  if (code == 111 || text.contains('refused')) {
    return '${uri.host} refused the connection. Is Komodo Core running on this port?';
  }
  if (code == 101 || text.contains('unreachable')) return 'No route to ${uri.host}. Check your network or VPN';
  if (text.contains('timed out')) return 'Connecting to ${uri.host} timed out';
  return message.isEmpty ? 'Connection to ${uri.host} failed' : message;
}
