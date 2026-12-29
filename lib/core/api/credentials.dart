import 'dart:convert';
import 'dart:typed_data';

/// How the app proves who it is to Komodo Core.
sealed class Credentials {
  const Credentials();

  Map<String, dynamic> toJson();

  static Credentials fromJson(Map<String, dynamic> json) {
    return switch (json['kind']) {
      'api_key' => ApiKeyCredentials(key: json['key'] as String, secret: json['secret'] as String),
      'jwt' => JwtCredentials(
        jwt: json['jwt'] as String,
        username: json['username'] as String? ?? '',
        password: json['password'] as String?,
      ),
      'signing_key' => SigningKeyCredentials(seed: base64Decode(json['seed'] as String)),
      _ => throw const FormatException('Unknown credential kind'),
    };
  }
}

/// An api key and secret, sent as `X-API-KEY` and `X-API-SECRET`.
final class ApiKeyCredentials extends Credentials {
  const ApiKeyCredentials({required this.key, required this.secret});
  final String key;
  final String secret;

  @override
  Map<String, dynamic> toJson() => {'kind': 'api_key', 'key': key, 'secret': secret};
}

/// A login session from a username and password.
///
/// The session expires. The username and password are kept with it, in the
/// same encrypted storage as every other secret, so the app can start a new
/// session by itself. They are sent only to `/auth/login` of their server.
final class JwtCredentials extends Credentials {
  const JwtCredentials({required this.jwt, required this.username, this.password});

  /// The session token, or empty after the person signed out.
  final String jwt;
  final String username;

  /// Null when the server was saved by a version that didn't keep it.
  final String? password;

  /// Whether a new session can be started without asking the person.
  bool get canSignIn => username.isNotEmpty && (password ?? '').isNotEmpty;

  JwtCredentials withToken(String jwt) => JwtCredentials(jwt: jwt, username: username, password: password);

  /// The expiry time encoded in the token, if it has one.
  DateTime? get expiresAt {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = payload is Map ? payload['exp'] : null;
      if (exp is num) {
        // Seconds, or milliseconds when the value is that large.
        final ms = exp > 100000000000 ? exp.toInt() : exp.toInt() * 1000;
        return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      }
    } catch (_) {}
    return null;
  }

  bool get isExpired => expiresWithin(Duration.zero);

  /// Whether the token ends within [margin], going by the phone's clock.
  bool expiresWithin(Duration margin) {
    final e = expiresAt;
    return e != null && DateTime.now().toUtc().add(margin).isAfter(e);
  }

  @override
  Map<String, dynamic> toJson() => {'kind': 'jwt', 'jwt': jwt, 'username': username, 'password': ?password};
}

/// An Ed25519 signing key. Only the public key is known to Komodo, and the
/// private key never leaves the device: each request is signed with it.
final class SigningKeyCredentials extends Credentials {
  SigningKeyCredentials({required Uint8List seed}) : seed = Uint8List.fromList(seed) {
    if (seed.length != 32) throw const FormatException('An Ed25519 private key is 32 bytes');
  }

  /// The 32 byte Ed25519 private key seed.
  final Uint8List seed;

  @override
  Map<String, dynamic> toJson() => {'kind': 'signing_key', 'seed': base64Encode(seed)};
}

enum AuthMethod {
  apiKey('API key'),
  password('Username and password'),
  signingKey('Signing key');

  const AuthMethod(this.label);
  final String label;

  static AuthMethod of(Credentials c) => switch (c) {
    ApiKeyCredentials() => apiKey,
    JwtCredentials() => password,
    SigningKeyCredentials() => signingKey,
  };
}
