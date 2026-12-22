import '../api/credentials.dart';

/// One Komodo Core the app can connect to. Secrets are not part of the
/// profile: they live in encrypted storage under [id].
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.address,
    required this.method,
    this.allowInsecureHttp = false,
    this.pinnedCertSha256,
    this.username,
    this.lastVersion,
  });

  final String id;
  final String name;

  /// Base address of Komodo Core, like `https://komodo.example.com`.
  final Uri address;
  final AuthMethod method;

  /// The person chose to send credentials over plain HTTP for this server.
  final bool allowInsecureHttp;

  /// SHA-256 of the certificate the person chose to trust for this server,
  /// as lowercase hex. Only used when Android does not trust the certificate.
  final String? pinnedCertSha256;
  final String? username;

  /// Komodo Core version seen on the last connection.
  final String? lastVersion;

  bool get isHttp => address.scheme == 'http';

  String get displayAddress {
    final a = address.toString();
    return a.endsWith('/') ? a.substring(0, a.length - 1) : a;
  }

  ServerProfile copyWith({
    String? name,
    Uri? address,
    AuthMethod? method,
    bool? allowInsecureHttp,
    String? pinnedCertSha256,
    bool clearPin = false,
    String? username,
    String? lastVersion,
  }) {
    return ServerProfile(
      id: id,
      name: name ?? this.name,
      address: address ?? this.address,
      method: method ?? this.method,
      allowInsecureHttp: allowInsecureHttp ?? this.allowInsecureHttp,
      pinnedCertSha256: clearPin ? null : (pinnedCertSha256 ?? this.pinnedCertSha256),
      username: username ?? this.username,
      lastVersion: lastVersion ?? this.lastVersion,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'address': address.toString(),
        'method': method.name,
        'allowInsecureHttp': allowInsecureHttp,
        'pinnedCertSha256': pinnedCertSha256,
        'username': username,
        'lastVersion': lastVersion,
      };

  static ServerProfile fromJson(Map<String, dynamic> j) => ServerProfile(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'Komodo',
        address: Uri.parse(j['address'] as String),
        method: AuthMethod.values.firstWhere((m) => m.name == j['method'], orElse: () => AuthMethod.apiKey),
        allowInsecureHttp: j['allowInsecureHttp'] as bool? ?? false,
        pinnedCertSha256: j['pinnedCertSha256'] as String?,
        username: j['username'] as String?,
        lastVersion: j['lastVersion'] as String?,
      );
}

/// Checks and normalises an address typed by a person.
///
/// Returns the base address with no trailing slash, query or fragment, or
/// throws a [FormatException] with a message to show.
Uri normaliseAddress(String input) {
  var text = input.trim();
  if (text.isEmpty) throw const FormatException('Enter the address of Komodo Core');
  if (!text.contains('://')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) {
    throw const FormatException('Enter an address like https://komodo.example.com');
  }
  if (uri.scheme != 'https' && uri.scheme != 'http') {
    throw const FormatException('The address must start with https:// or http://');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const FormatException("Don't put a username or password in the address");
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path);
}
