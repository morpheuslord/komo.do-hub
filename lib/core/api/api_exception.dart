/// Errors from talking to Komodo Core or another system, each with a message a person can act on.
sealed class KomodoException implements Exception {
  const KomodoException(this.message, {this.trace = const []});

  final String message;

  /// The error trace Core sent, most specific last.
  final List<String> trace;

  /// A short title for an error banner.
  String get title;

  @override
  String toString() => '$runtimeType: $message';
}

/// The same errors under a name that fits systems other than Komodo.
typedef SystemException = KomodoException;

/// Core refused the credentials (401) or the user lacks permission (403).
final class AuthException extends KomodoException {
  const AuthException(super.message, {super.trace, required this.status});
  final int status;

  bool get isPermission => status == 403;

  @override
  String get title => isPermission ? 'Not allowed' : 'Sign-in needed';
}

/// Core answered with an error for this request (4xx other than auth, 5xx).
final class ServerException extends KomodoException {
  const ServerException(super.message, {super.trace, required this.status, this.product = 'Komodo Core'});
  final int status;

  /// What answered, for the title.
  final String product;

  bool get isTransient => status == 408 || status == 429 || status >= 500;

  @override
  String get title => switch (status) {
    404 => 'Not found',
    429 => 'Too many requests',
    >= 500 => '$product error',
    _ => 'Request refused',
  };
}

/// The terminal asked for doesn't exist on its server yet.
final class TerminalMissingException extends KomodoException {
  const TerminalMissingException(super.message);

  @override
  String get title => 'No terminal yet';
}

/// Core could not be reached: no network, DNS failure, refused connection or
/// a timeout.
final class NetworkException extends KomodoException {
  const NetworkException(super.message, {this.timedOut = false, this.product = 'Komodo'});
  final bool timedOut;

  /// What couldn't be reached, for the title.
  final String product;

  @override
  String get title => timedOut ? 'Timed out' : "Can't reach $product";
}

/// The TLS certificate of Core is not trusted by Android and not pinned.
final class UntrustedCertificateException extends KomodoException {
  const UntrustedCertificateException(super.message, {required this.host, required this.port});
  final String host;
  final int port;

  @override
  String get title => 'Certificate not trusted';
}

/// The certificate changed from the one pinned for this server.
final class PinMismatchException extends KomodoException {
  const PinMismatchException(super.message, {required this.host, required this.port, required this.pinned});

  /// The SHA-256 of the certificate that was expected.
  final String pinned;
  final String host;
  final int port;

  @override
  String get title => 'Certificate changed';
}

/// The answer could not be read, for example an HTML page from a proxy.
final class ProtocolException extends KomodoException {
  const ProtocolException(super.message);

  @override
  String get title => 'Unexpected answer';
}

/// Something the app itself refused to do, like a request over HTTP without
/// the profile allowing it.
final class ClientException extends KomodoException {
  const ClientException(super.message);

  @override
  String get title => 'Not sent';
}
