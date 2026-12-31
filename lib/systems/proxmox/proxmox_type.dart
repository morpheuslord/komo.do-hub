import 'dart:convert';

import '../../core/api/api_exception.dart';
import '../../core/app_name.dart';
import '../../core/util/json.dart';
import '../core/system_client.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';
import '../forms/api_schema.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import 'pickers.dart';
import 'proxmox_api.dart';
import 'proxmox_client.dart';

/// How long a Proxmox ticket works.
const proxmoxTicketLife = Duration(hours: 2);

/// Signing in to any Proxmox product: every password realm with every second
/// factor an app can answer, OpenID realms and API tokens.
abstract class ProxmoxType extends SystemType {
  const ProxmoxType();

  ProxmoxProduct get product;

  @override
  String get id => product.name;

  @override
  String get name => product.label;

  @override
  SystemClient client(SystemProfile profile, SystemCredentials credentials, {SystemKeeper? keeper}) =>
      ProxmoxClient(product, profile: profile, credentials: credentials, keeper: keeper);

  @override
  Future<SignInOptions> options(SystemClient anonymous) async {
    final domains = jList(await anonymous.request('GET', '/access/domains', null));
    final realms = [
      for (final d in domains)
        SignInRealm(
          id: d.str('realm'),
          label: d.str('comment').isEmpty ? d.str('realm') : '${d.str('comment')} (${d.str('realm')})',
          outside: d.str('type') == 'openid',
          isDefault: d.integer('default') == 1 || d.boolean('default'),
        ),
    ];
    return SignInOptions(
      methods: [
        SystemAuthMethod.password,
        SystemAuthMethod.token,
        if (realms.any((r) => r.outside)) SystemAuthMethod.browser,
      ],
      realms: realms,
    );
  }

  @override
  Future<SignInStep> signIn(SystemClient anonymous, {required String username, required String password}) async {
    final answer = await anonymous.requestRaw(
      'POST',
      '/access/ticket',
      null,
      body: {'username': username, 'password': password},
    );
    final data = J.of(anonymous.decode(answer.status, answer.reason, answer.text));
    final ticket = data.str('ticket');
    final challenge = tfaChallenge(ticket);
    if (challenge == null) return SignInDone(_session(username, data, answer.cookies));
    return SignInNeedsCode(
      factors: [
        if (_offers(challenge['totp'])) SecondFactor.totp,
        if (_offers(challenge['yubico'])) SecondFactor.yubico,
        if (_offers(challenge['recovery'])) SecondFactor.recovery,
      ],
      others: [
        if (_offers(challenge['webauthn'])) 'a passkey or security key',
        if (_offers(challenge['u2f'])) 'a U2F security key',
      ],
      answer: (factor, code) async {
        final second = await anonymous.requestRaw(
          'POST',
          '/access/ticket',
          null,
          body: {
            'username': username,
            'tfa-challenge': ticket,
            'password': '${factor.name}:${factor == SecondFactor.totp ? code.replaceAll(' ', '') : code.trim()}',
          },
        );
        final done = J.of(anonymous.decode(second.status, second.reason, second.text));
        return _session(username, done, second.cookies);
      },
    );
  }

  SystemCredentials _session(String username, J data, Map<String, String> cookies) {
    // Newer products send the ticket only as a cookie.
    final ticket = data.strOrNull('ticket') ?? cookies['__Host-${product.code}AuthCookie'];
    if (ticket == null || ticket.isEmpty) throw ProtocolException('$name answered without a ticket');
    return SystemCredentials(
      username: data.str('username', username),
      session: SystemSession(
        ticket: ticket,
        csrf: data.strOrNull('CSRFPreventionToken'),
        issuedAt: DateTime.now(),
        lifetime: proxmoxTicketLife,
      ),
    );
  }

  @override
  Future<SystemCredentials?> extend(SystemClient client, SystemCredentials c) async {
    final session = c.session;
    if (session == null) return null;
    // Datacenter Manager takes the old ticket from the cookie, the others as
    // the password. No second factor is asked for either way.
    final byCookie = product == ProxmoxProduct.pdm;
    final answer = await client.requestRaw(
      'POST',
      '/access/ticket',
      byCookie ? c.withoutToken() : null,
      body: {'username': c.username, if (!byCookie) 'password': session.ticket},
    );
    final data = J.of(client.decode(answer.status, answer.reason, answer.text));
    if (tfaChallenge(data.str('ticket')) != null) return null;
    return c.copyWith(session: _session(c.username, data, answer.cookies).session);
  }

  @override
  Future<BrowserLogin> browserLogin(SystemClient anonymous, SignInRealm realm, {required Uri returnsTo}) async {
    // The product checks that both calls name the same address, and the
    // provider that it is one it knows.
    final back = '$returnsTo';
    final url = await anonymous.request(
      'POST',
      '/access/openid/auth-url',
      null,
      body: {'realm': realm.id, 'redirect-url': back},
    );
    final page = Uri.tryParse('$url');
    if (page == null || page.host.isEmpty) throw ProtocolException('$name gave no login page for ${realm.label}');
    if (page.scheme != 'https') {
      throw ClientException('The login page of ${realm.label} isn’t encrypted, so the app doesn’t open it');
    }
    final state = page.queryParameters['state'] ?? '';
    if (state.length < 16 || page.queryParameters['redirect_uri'] != back) {
      throw ProtocolException('$name gave a login page for ${realm.label} that can’t be told from another one');
    }
    // The client that asked may be closed by the time the person is back.
    final profile = anonymous.profile;
    return BrowserLogin(
      page: page,
      state: state,
      finish: (answer) async {
        final c = client(profile, const SystemCredentials());
        try {
          final got = await c.requestRaw(
            'POST',
            '/access/openid/login',
            null,
            body: {
              'state': answer.queryParameters['state'],
              'code': answer.queryParameters['code'],
              'redirect-url': back,
            },
          );
          final data = J.of(c.decode(got.status, got.reason, got.text));
          return _session(data.str('username'), data, got.cookies);
        } finally {
          c.close();
        }
      },
    );
  }

  @override
  TokenFields get tokenFields => TokenFields(
    idLabel: 'Token ID',
    idHint: 'root@pam!phone',
    secretLabel: 'Secret',
    secretHint: 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx',
    where: switch (product) {
      ProxmoxProduct.pve =>
        'Make one in Proxmox VE under Datacenter, Permissions, API Tokens. With Privilege Separation on, the token '
            'needs its own permissions',
      ProxmoxProduct.pbs =>
        'Make one in Backup Server under Configuration, Access Control, API Token. It needs its own permissions',
      ProxmoxProduct.pdm =>
        'Make one in Datacenter Manager under Configuration, Access Control, API Tokens. It needs its own permissions',
    },
  );

  @override
  SystemCredentials token({required String id, required String secret}) {
    // The whole header is often pasted: PVEAPIToken=root@pam!phone=uuid.
    var text = secret.isEmpty ? id : secret;
    text = text.replaceFirst(RegExp('^(Authorization: *)?${product.code}APIToken='), '');
    var name = id.replaceFirst(RegExp('^(Authorization: *)?${product.code}APIToken='), '');
    final whole = RegExp(r'^([^\s=]+@[^\s=!]+![^\s=:]+)[=:](\S+)$').firstMatch(text);
    if (whole != null) {
      name = whole[1]!;
      text = whole[2]!;
    }
    if (!RegExp(r'^[^\s!]+@[^\s!@]+![A-Za-z][A-Za-z0-9._-]+$').hasMatch(name)) {
      throw const FormatException('A token ID looks like root@pam!phone: the user, the realm and the token’s name');
    }
    if (text.isEmpty || text.contains(RegExp(r'\s'))) throw const FormatException('Enter the secret of the token');
    return SystemCredentials(username: name.split('!').first, tokenId: name, tokenSecret: text);
  }

  @override
  TokenMaker get tokens => ProxmoxTokenMaker(product);

  @override
  Future<ApiSchema> schema(SystemClient client) => loadProxmoxSchema(client as ProxmoxClient);

  @override
  Future<ApiRights> rights(SystemClient client) => loadProxmoxRights(client);

  @override
  Future<dynamic> call(SystemClient client, String verb, String path, Map<String, Object?> values, {String? label}) =>
      callProxmox(client as ProxmoxClient, verb, path, values, label: label);

  @override
  Picker? picker(FieldSpec field) => proxmoxPicker(product, field);

  /// Some steps are for root@pam in person, not for any token.
  @override
  bool wantsPerson(AuthException refusal) =>
      refusal.message.toLowerCase().contains(RegExp('root@pam|api token|token not allowed|user != root'));
}

bool _offers(Object? value) => switch (value) {
  null || false || 'unavailable' => false,
  final List<dynamic> keys => keys.isNotEmpty,
  _ => true,
};

/// The second factors an account has, read from the ticket of a sign-in that
/// isn't finished: `PVE:!tfa!{…}:TIME::SIGNATURE`. Null for a real ticket.
Map<String, dynamic>? tfaChallenge(String ticket) {
  const mark = ':!tfa!';
  final i = ticket.indexOf(mark);
  if (i < 0) return null;
  final rest = ticket.substring(i + mark.length);
  final end = rest.indexOf(':');
  try {
    final json = jsonDecode(Uri.decodeComponent(end < 0 ? rest : rest.substring(0, end)));
    return json is Map<String, dynamic> ? json : const {};
  } catch (_) {
    return const {};
  }
}

/// Makes and deletes this app's API token on a Proxmox product.
class ProxmoxTokenMaker extends TokenMaker {
  const ProxmoxTokenMaker(this.product);
  final ProxmoxProduct product;

  static const _full = TokenAccess(
    id: 'full',
    label: 'Everything your account may do',
    detail: 'Every screen and step of the app works as with your own sign-in',
  );

  @override
  List<TokenAccess> get levels => [
    _full,
    if (product == ProxmoxProduct.pve) ...const [
      TokenAccess(
        id: 'guests',
        label: 'Guests, storage and backups',
        detail: 'Manage virtual machines, containers, storage content and backups. The rest is view only',
      ),
    ],
    const TokenAccess(id: 'view', label: 'View only', detail: 'Nothing can be started, changed or deleted'),
  ];

  @override
  bool get canExpire => true;

  /// The roles for a level, or none when the token copies the account.
  List<String> _roles(TokenAccess access) => switch ((product, access.id)) {
    (ProxmoxProduct.pve, 'full') => const [],
    (ProxmoxProduct.pve, 'guests') => const ['PVEVMAdmin', 'PVEDatastoreAdmin', 'PVEAuditor'],
    (ProxmoxProduct.pve, _) => const ['PVEAuditor'],
    (ProxmoxProduct.pbs, 'full') => const ['Admin'],
    (ProxmoxProduct.pbs, _) => const ['Audit'],
    (ProxmoxProduct.pdm, 'full') => const ['Administrator'],
    (ProxmoxProduct.pdm, _) => const ['Auditor'],
  };

  String _path(String username, String token) =>
      '/access/users/${Uri.encodeComponent(username)}/token/${Uri.encodeComponent(token)}';

  @override
  Future<SystemCredentials> make(
    SystemClient client, {
    required String name,
    required TokenAccess access,
    DateTime? expires,
    String? password,
  }) async {
    final username = client.credentials.username;
    final roles = _roles(access);
    final made = J.of(
      await client.post(
        _path(username, name),
        body: {
          'comment': '$appName on an Android phone',
          if (product == ProxmoxProduct.pve) 'privsep': roles.isNotEmpty,
          if (expires != null) 'expire': expires.millisecondsSinceEpoch ~/ 1000,
        },
      ),
    );
    final id = '$username!$name';
    final credentials = SystemCredentials(
      username: username,
      session: client.credentials.session,
      tokenId: id,
      tokenSecret: made.str('value'),
    );
    try {
      for (final role in roles) {
        await client.put(
          '/access/acl',
          body: {
            'path': '/',
            'propagate': true,
            if (product == ProxmoxProduct.pve) ...{'roles': role, 'tokens': id} else ...{'role': role, 'auth-id': id},
          },
        );
      }
      await client.check(credentials);
    } on SystemException catch (e) {
      // Leave nothing behind that doesn't work.
      try {
        await client.delete(_path(username, name));
      } on SystemException catch (_) {}
      if (e is AuthException && e.isPermission) {
        throw const ClientException(
          'Your account may not give a token its own permissions. Choose "Everything your account may do", or ask '
          'whoever manages the server',
        );
      }
      rethrow;
    }
    return credentials;
  }

  @override
  Future<void> delete(SystemClient client, SystemCredentials c) async {
    final parts = c.tokenId.split('!');
    if (parts.length != 2) return;
    try {
      await client.delete(_path(parts[0], parts[1]));
    } on ServerException catch (e) {
      // Already gone.
      if (e.message.contains('no such token') || e.status == 404) return;
      rethrow;
    }
  }
}
