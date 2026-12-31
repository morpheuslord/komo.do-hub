import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/icons.dart';
import '../core/system_client.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';
import '../forms/api_schema.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import 'pickers.dart';
import 'portainer_api.dart';
import 'portainer_client.dart';
import 'portainer_home.dart';

class PortainerType extends SystemType {
  const PortainerType();

  @override
  String get id => 'portainer';
  @override
  String get name => 'Portainer';
  @override
  String get summary => 'Docker, Swarm, Podman and Kubernetes';

  @override
  MarkShape get mark => MarkShape.containers;
  @override
  IconData get icon => Ic.container;
  @override
  int get defaultPort => 9443;
  @override
  String get example => 'https://portainer.example.com:9443';

  @override
  SystemClient client(SystemProfile profile, SystemCredentials credentials, {SystemKeeper? keeper}) =>
      PortainerClient(profile: profile, credentials: credentials, keeper: keeper);

  @override
  Future<SignInOptions> options(SystemClient anonymous) async {
    final s = J.of(await anonymous.request('GET', '/settings/public', null));
    // 1 is its own accounts, 2 LDAP or Active Directory, 3 OAuth.
    final oauth = s.integer('AuthenticationMethod') == 3 && s.str('OAuthLoginURI').isNotEmpty;
    return SignInOptions(
      methods: oauth
          ? const [SystemAuthMethod.token, SystemAuthMethod.password]
          : const [SystemAuthMethod.password, SystemAuthMethod.token],
      notes: {
        // Portainer only ever sends people back to its own page, so another
        // app can't take part in that login.
        if (oauth)
          SystemAuthMethod.token:
              'This Portainer signs people in through your OAuth provider, and only on its own page. Sign in there in '
              'your browser, make an access token under My account, and paste it here. The app stays signed in with it',
        SystemAuthMethod.password: switch (s.integer('AuthenticationMethod')) {
          2 => 'Use your LDAP or Active Directory account. The password is saved encrypted on this phone',
          3 => 'With OAuth turned on, only the first administrator can use a password',
          _ => 'The password is saved encrypted on this phone, so the app can sign you in again when the session ends',
        },
      },
    );
  }

  @override
  Future<SignInStep> signIn(SystemClient anonymous, {required String username, required String password}) async {
    final answer = J.of(
      await anonymous.request('POST', '/auth', null, body: {'username': username, 'password': password}),
    );
    return SignInDone(_session(username, answer.str('jwt')));
  }

  static SystemCredentials _session(String username, String jwt) {
    if (jwt.isEmpty) throw const ProtocolException('Portainer answered without a session');
    final claims = jwtClaims(jwt);
    final now = DateTime.now();
    final exp = claims.integer('exp'), iat = claims.integer('iat', now.millisecondsSinceEpoch ~/ 1000);
    return SystemCredentials(
      username: claims.str('username', username),
      session: SystemSession(
        ticket: jwt,
        issuedAt: now,
        // The server's own span, so a wrong clock on the phone doesn't matter.
        lifetime: exp > iat ? Duration(seconds: exp - iat) : const Duration(hours: 8),
      ),
    );
  }

  @override
  TokenFields get tokenFields => const TokenFields(
    secretLabel: 'Access token',
    secretHint: 'ptr_…',
    where: 'Make one in Portainer under your user name, My account, Access tokens. It may do what your account may do',
  );

  @override
  SystemCredentials token({required String id, required String secret}) {
    final text = secret.replaceFirst(RegExp('^X-API-Key: *', caseSensitive: false), '').trim();
    if (text.isEmpty || text.contains(RegExp(r'\s'))) throw const FormatException('Enter the access token');
    return SystemCredentials(tokenSecret: text);
  }

  @override
  TokenMaker get tokens => const _PortainerTokens();

  @override
  Future<SystemHealth> health(SystemClient client) => portainerHealth(client);

  @override
  Future<ApiSchema> schema(SystemClient client) => _schema ??= loadPortainerSchema();
  static Future<ApiSchema>? _schema;

  @override
  Future<ApiRights> rights(SystemClient client) => loadPortainerRights(client);

  @override
  Future<dynamic> call(
    SystemClient client,
    String verb,
    String path,
    Map<String, Object?> values, {
    String? label,
  }) async => callPortainer(client as PortainerClient, verb, path, values, schema: await schema(client));

  @override
  Picker? picker(FieldSpec field) => portainerPicker(field);

  @override
  Widget home(String systemId) => PortainerHome(system: systemId);
}

/// The claims of a JWT, unchecked: only for its lifetime and user name.
J jwtClaims(String jwt) {
  final parts = jwt.split('.');
  if (parts.length != 3) return const J({});
  try {
    return J.of(jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))));
  } catch (_) {
    return const J({});
  }
}

class _PortainerTokens extends TokenMaker {
  const _PortainerTokens();

  @override
  List<TokenAccess> get levels => const [
    TokenAccess(
      id: 'full',
      label: 'Everything your account may do',
      detail: 'Portainer can’t limit an access token or let it end by itself: it may do everything your account may do',
    ),
  ];

  @override
  bool get canExpire => false;

  @override
  Future<SystemCredentials> make(
    SystemClient client, {
    required String name,
    required TokenAccess access,
    DateTime? expires,
    String? password,
  }) async {
    final me = J.of(await client.get('/users/me'));
    final made = J.of(
      await client.post('/users/${me.integer('Id')}/tokens', body: {'description': name, 'password': password ?? ''}),
    );
    final credentials = SystemCredentials(
      username: me.str('Username'),
      session: client.credentials.session,
      tokenId: '${me.integer('Id')}/${made.obj('apiKey').integer('id')}',
      tokenSecret: made.str('rawAPIKey'),
    );
    await client.check(credentials);
    return credentials;
  }

  @override
  Future<void> delete(SystemClient client, SystemCredentials c) async {
    final ids = c.tokenId.split('/');
    if (ids.length != 2) return;
    try {
      await client.delete('/users/${ids[0]}/tokens/${ids[1]}');
    } on ServerException catch (e) {
      if (e.status == 404) return;
      rethrow;
    }
  }
}

/// One look at every environment of a Portainer.
Future<SystemHealth> portainerHealth(SystemClient client) async {
  final environments = jList(await client.get('/endpoints', query: {'excludeSnapshotRaw': true}));
  var running = 0, stopped = 0, unhealthy = 0;
  final problems = <String>[];
  for (final e in environments) {
    final snaps = e.objs('Snapshots');
    if (snaps.isNotEmpty) {
      running += snaps.first.integer('RunningContainerCount');
      stopped += snaps.first.integer('StoppedContainerCount');
      unhealthy += snaps.first.integer('UnhealthyContainerCount');
    }
    // Edge agents report by themselves and have no status here.
    final edge = const {4, 7}.contains(e.integer('Type'));
    if (!edge && e.integer('Status') == 2) problems.add('${e.str('Name')} is down');
  }
  if (unhealthy > 0) problems.add('$unhealthy unhealthy ${unhealthy == 1 ? 'container' : 'containers'}');
  return SystemHealth(
    summary: [
      '${environments.length} ${environments.length == 1 ? 'environment' : 'environments'}',
      if (running + stopped > 0) '$running of ${running + stopped} containers running',
    ].join(', '),
    version: await (client as PortainerClient).version(),
    problems: problems,
  );
}
