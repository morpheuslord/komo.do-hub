/// How the app signs in to a system other than Komodo.
enum SystemAuthMethod {
  /// An API token or access token made by the person or by this app.
  token('API token'),

  /// A username and password, with a second factor when the account has one.
  password('Username and password'),

  /// The login page of an outside identity provider: OpenID or OAuth.
  browser('Login page');

  const SystemAuthMethod(this.label);
  final String label;
}

/// One saved connection to a system other than Komodo. Secrets are not part
/// of it: they live in encrypted storage under [id].
class SystemProfile {
  const SystemProfile({
    required this.id,
    required this.type,
    required this.name,
    required this.address,
    required this.method,
    this.username,
    this.allowInsecureHttp = false,
    this.pinnedCertSha256,
    this.lastVersion,
    this.paused = false,
  });

  final String id;

  /// The id of its [SystemType], like `pve`.
  final String type;
  final String name;

  /// Base address, like `https://pve.example.com:8006`.
  final Uri address;
  final SystemAuthMethod method;

  /// Who the app is signed in as, with the realm where there is one.
  final String? username;

  /// The person chose to send credentials over plain HTTP to this system.
  final bool allowInsecureHttp;

  /// SHA-256 of the certificate the person chose to trust, lowercase hex.
  final String? pinnedCertSha256;
  final String? lastVersion;

  /// Turned off by the person: the app doesn't contact it.
  final bool paused;

  bool get isHttp => address.scheme == 'http';
  int get port => address.hasPort ? address.port : (isHttp ? 80 : 443);

  String get displayAddress {
    final a = address.toString();
    return a.endsWith('/') ? a.substring(0, a.length - 1) : a;
  }

  SystemProfile copyWith({
    String? name,
    Uri? address,
    SystemAuthMethod? method,
    String? username,
    bool? allowInsecureHttp,
    String? pinnedCertSha256,
    bool clearPin = false,
    String? lastVersion,
    bool? paused,
  }) => SystemProfile(
    id: id,
    type: type,
    name: name ?? this.name,
    address: address ?? this.address,
    method: method ?? this.method,
    username: username ?? this.username,
    allowInsecureHttp: allowInsecureHttp ?? this.allowInsecureHttp,
    pinnedCertSha256: clearPin ? null : (pinnedCertSha256 ?? this.pinnedCertSha256),
    lastVersion: lastVersion ?? this.lastVersion,
    paused: paused ?? this.paused,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'name': name,
    'address': address.toString(),
    'method': method.name,
    'username': username,
    'allowInsecureHttp': allowInsecureHttp,
    'pinnedCertSha256': pinnedCertSha256,
    'lastVersion': lastVersion,
    'paused': paused,
  };

  static SystemProfile fromJson(Map<String, dynamic> j) => SystemProfile(
    id: j['id'] as String,
    type: j['type'] as String,
    name: j['name'] as String? ?? '',
    address: Uri.parse(j['address'] as String),
    method: SystemAuthMethod.values.firstWhere((m) => m.name == j['method'], orElse: () => SystemAuthMethod.token),
    username: j['username'] as String?,
    allowInsecureHttp: j['allowInsecureHttp'] as bool? ?? false,
    pinnedCertSha256: j['pinnedCertSha256'] as String?,
    lastVersion: j['lastVersion'] as String?,
    paused: j['paused'] as bool? ?? false,
  );
}

/// A login session: what the system handed out for a password, a second
/// factor or an outside login. It runs out after some hours.
class SystemSession {
  const SystemSession({required this.ticket, required this.issuedAt, required this.lifetime, this.csrf});

  final String ticket;

  /// Sent with every request that changes something, where the system asks.
  final String? csrf;
  final DateTime issuedAt;
  final Duration lifetime;

  Duration get _age => DateTime.now().difference(issuedAt);

  /// Whether it has run out, going by this phone's clock.
  bool get isOver => _age >= lifetime - const Duration(seconds: 30);

  /// Past half of its life: time to renew it, while it still works.
  bool get isAging => _age >= lifetime ~/ 2;

  Map<String, dynamic> toJson() => {
    'ticket': ticket,
    'csrf': csrf,
    'issuedAt': issuedAt.millisecondsSinceEpoch,
    'lifetime': lifetime.inSeconds,
  };

  static SystemSession? fromJson(Object? json) {
    if (json is! Map || json['ticket'] is! String) return null;
    return SystemSession(
      ticket: json['ticket'] as String,
      csrf: json['csrf'] as String?,
      issuedAt: DateTime.fromMillisecondsSinceEpoch((json['issuedAt'] as num?)?.toInt() ?? 0),
      lifetime: Duration(seconds: (json['lifetime'] as num?)?.toInt() ?? 0),
    );
  }
}

/// Everything secret about one connection, kept only in encrypted storage.
///
/// A token, when there is one, signs every request. A password sign-in with
/// a second factor can add a token made for the app ([tokenMadeHere]), so
/// that later sign-ins need no code.
class SystemCredentials {
  const SystemCredentials({
    this.username = '',
    this.password,
    this.session,
    this.tokenId = '',
    this.tokenSecret,
    this.tokenMadeHere = false,
  });

  /// The full user name, like `root@pam`.
  final String username;
  final String? password;
  final SystemSession? session;

  /// What names the token on the system: `user@realm!name` on Proxmox, and
  /// the numeric `user/key` ids on Portainer when the app made it.
  final String tokenId;
  final String? tokenSecret;

  /// The app made this token, so it can offer to delete it again.
  final bool tokenMadeHere;

  bool get hasToken => (tokenSecret ?? '').isNotEmpty;
  bool get hasPassword => username.isNotEmpty && (password ?? '').isNotEmpty;

  SystemCredentials copyWith({
    String? username,
    String? password,
    SystemSession? session,
    bool clearSession = false,
    String? tokenId,
    String? tokenSecret,
    bool? tokenMadeHere,
  }) => SystemCredentials(
    username: username ?? this.username,
    password: password ?? this.password,
    session: clearSession ? null : (session ?? this.session),
    tokenId: tokenId ?? this.tokenId,
    tokenSecret: tokenSecret ?? this.tokenSecret,
    tokenMadeHere: tokenMadeHere ?? this.tokenMadeHere,
  );

  /// The same without its token, for steps a system refuses tokens for.
  SystemCredentials withoutToken() => SystemCredentials(username: username, password: password, session: session);

  Map<String, dynamic> toJson() => {
    'username': username,
    'password': ?password,
    'session': ?session?.toJson(),
    if (hasToken) ...{'tokenId': tokenId, 'tokenSecret': tokenSecret, 'tokenMadeHere': tokenMadeHere},
  };

  static SystemCredentials fromJson(Map<String, dynamic> j) => SystemCredentials(
    username: j['username'] as String? ?? '',
    password: j['password'] as String?,
    session: SystemSession.fromJson(j['session']),
    tokenId: j['tokenId'] as String? ?? '',
    tokenSecret: j['tokenSecret'] as String?,
    tokenMadeHere: j['tokenMadeHere'] as bool? ?? false,
  );
}

/// Checks an address typed for a system. With neither a scheme nor a port,
/// [defaultPort] is added: `pve.lan` becomes `https://pve.lan:8006`.
Uri systemAddress(String input, {required int defaultPort, required String example}) {
  var text = input.trim();
  if (text.isEmpty) throw FormatException('Enter an address like $example');
  final bare = !text.contains('://');
  if (bare) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) throw FormatException('Enter an address like $example');
  if (uri.scheme != 'https' && uri.scheme != 'http') {
    throw const FormatException('The address must start with https:// or http://');
  }
  if (uri.userInfo.isNotEmpty) throw const FormatException("Don't put a username or password in the address");
  // Pasted from a browser: `/#v1:0:...` and a trailing slash say nothing.
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final port = uri.hasPort ? uri.port : (bare ? defaultPort : null);
  return Uri(scheme: uri.scheme, host: uri.host, port: port, path: path);
}
