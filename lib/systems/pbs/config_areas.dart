import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/area.dart';
import '../forms/form_model.dart';
import '../proxmox/more_pages.dart';
import '../proxmox/rights_screen.dart';
import '../proxmox/shared_areas.dart';
import '../proxmox/words.dart';
import 'models.dart';

/// Everything under "Configuration" in Backup Server's own interface.

final pbsUsers = Area(
  'Users',
  Ic.users,
  '/access/users',
  item: '/access/users/{userid}',
  line: (j) => dots(['${j.str('firstname')} ${j.str('lastname')}'.trim(), j.str('email'), first(j.str('comment'))]),
  state: (j) => flag(j, 'totp-locked') || j.integer('tfa-locked-until') > 0
      ? ('Two-factor locked', Tone.danger)
      : onOff(j, enable: 'enable'),
  create: FormPlan(
    note: 'Name and realm together, like ops@pbs. Only the realm pbs takes a password here',
    groups: const [
      FormGroup('User', ['userid', 'password', 'enable', 'expire']),
      FormGroup('Person', ['firstname', 'lastname', 'email', 'comment']),
    ],
    tweaks: {
      'enable': (f) => f.copyWith(label: 'May sign in'),
      'expire': (f) => f.copyWith(help: 'Seconds since 1970, or 0 for never'),
    },
    pickers: {'userid': (_) async => const []},
  ),
  createLabel: 'Add user',
  steps: [
    AreaStep(
      'Set password',
      Ic.keyRound,
      'PUT',
      '/access/password',
      plan: const FormPlan(hidden: {'userid'}),
      values: (j) => {'userid': j.str('userid')},
      done: 'Password changed',
    ),
    AreaStep(
      'Unlock two-factor',
      Ic.lockOpen,
      'PUT',
      '/access/users/{userid}/unlock-tfa',
      confirm: (_) =>
          'Too many wrong codes lock an account. If the person didn’t type them, somebody knows the password',
      when: (j) => flag(j, 'totp-locked') || j.integer('tfa-locked-until') > 0,
    ),
  ],
  children: [
    Area(
      'API tokens',
      Ic.key,
      '/access/users/{userid}/token',
      item: '/access/users/{userid}/token/{token-name}',
      idOf: (j) => j.str('token-name', j.str('tokenid').split('!').last),
      name: (j) => j.str('token-name', j.str('tokenid')),
      line: (j) => dots([if (j.integer('expire') > 0) 'ends ${when(j, 'expire')}', first(j.str('comment'))]),
      state: (j) => onOff(j, enable: 'enable'),
      note: 'A new token may do nothing until it gets permissions of its own',
      create: const FormPlan(),
      createPath: '/access/users/{userid}/token/{token-name}',
      createLabel: 'Add token',
      created: _tokenAnswer,
      steps: [
        AreaStep(
          'New secret',
          Ic.refreshCw,
          'PUT',
          '/access/users/{userid}/token/{token-name}',
          values: (_) => const {'regenerate': true},
          confirm: (_) => 'The old secret stops working at once, everywhere it is used',
          destructive: true,
          answer: _tokenAnswer,
        ),
      ],
      empty: 'No tokens',
      deleteText: (_) => 'Whatever signs in with this token stops working at once',
    ),
    twoFactor,
    PageEntry('What this user may do', Ic.listChecks, (s, p) => RightsScreen(system: s, who: p['userid']!)),
  ],
  deleteText: (j) => '${j.str('userid')} loses its tokens, second factors and permissions, and can’t sign in any more',
  typedDelete: true,
);

String? _tokenAnswer(Object? a) {
  final j = J.of(a);
  final id = j.str('tokenid'), value = j.str('value', j.str('secret'));
  return value.isEmpty ? null : [if (id.isNotEmpty) id, value].join('\n');
}

/// Who may do what. [below] keeps to one part of the server.
Area aclArea({String? below}) => Area(
  'Permissions',
  Ic.shieldCheck,
  '/access/acl',
  subtitle: 'Who may do what, and where',
  keep: below == null ? null : (j, _) => j.str('path') == below || j.str('path').startsWith('$below/'),
  name: (j) => '${j.str('ugid')}: ${j.str('roleid')}',
  line: (j) => dots(['On ${j.str('path')}', if (flag(j, 'propagate')) 'and everything below']),
  order: (a, b) => '${a.str('path')} ${a.str('ugid')}'.compareTo('${b.str('path')} ${b.str('ugid')}'),
  empty: 'No permissions',
  tools: [
    AreaStep(
      'Add permission',
      Ic.plus,
      'PUT',
      '/access/acl',
      plan: const FormPlan(
        groups: [
          FormGroup('Permission', ['path', 'auth-id', 'role', 'propagate']),
        ],
        hidden: {'delete', 'group', 'digest'},
        rest: false,
      ),
      preset: (_) => {'path': ?below, 'propagate': true},
      submit: 'Add',
      primary: true,
    ),
  ],
  steps: [
    AreaStep(
      'Remove',
      Ic.trash2,
      'PUT',
      '/access/acl',
      values: (j) => {'path': j.str('path'), 'role': j.str('roleid'), 'auth-id': j.str('ugid'), 'delete': true},
      confirm: (j) =>
          '${j.str('ugid')} loses ${j.str('roleid')} on ${j.str('path')} at once. If that is your own, you can lock '
          'yourself out',
      destructive: true,
    ),
  ],
);

const _realmPlan = FormPlan(
  groups: [
    FormGroup('Realm', [
      'realm', 'server1', 'server2', 'port', 'mode', 'verify', 'base-dn', 'user-attr', 'bind-dn', 'password', //
      'issuer-url', 'client-id', 'client-key', 'autocreate', 'username-claim',
    ]),
    FormGroup('Sync', ['sync-attributes', 'user-classes', 'filter', 'sync-defaults-options'], open: false),
    FormGroup('About it', ['default', 'comment']),
  ],
);

final realmSync = AreaStep(
  'Sync users',
  Ic.refreshCw,
  'POST',
  '/access/domains/{realm}/sync',
  plan: const FormPlan(note: 'Turn on "Dry run" first: the task’s log then says what would change, and nothing does'),
  preset: (_) => const {'dry-run': true},
  when: (j) => j.str('type') == 'ldap' || j.str('type') == 'ad',
  primary: true,
);

Area realmArea(String kind) => Area(
  _realmKinds[kind] ?? kind,
  Ic.doorOpen,
  '/config/access/$kind',
  item: '/config/access/$kind/{realm}',
  create: _realmPlan,
  steps: [if (kind != 'openid') realmSync],
  deleteText: (_) => 'Users of this realm stay in the list but can’t sign in any more',
  typedDelete: true,
);

const _realmKinds = {'ldap': 'LDAP', 'ad': 'Active Directory', 'openid': 'OpenID Connect'};

final pbsRealms = Area(
  'Realms',
  Ic.doorOpen,
  '/access/domains',
  subtitle: 'Where accounts come from: PAM, LDAP, OpenID',
  idKey: 'realm',
  item: '/config/access/{type}/{realm}',
  line: (j) => dots([j.str('type'), first(j.str('comment'))]),
  state: (j) => flag(j, 'default') ? ('Default', Tone.success) : null,
  types: _realmKinds,
  typeOf: (j) => j.str('type'),
  pathOfType: (t) => '/config/access/$t',
  create: _realmPlan,
  createLabel: 'Add realm',
  open: (system, place, j) => switch (j.str('type')) {
    'pam' ||
    'pbs' ||
    'pdm' => Area(j.str('realm'), Ic.doorOpen, '/config/access/${j.str('type')}', single: true).page(system, place),
    final t => realmArea(t).itemPage(system, {...place, 'realm': j.str('realm')}, j),
  },
);

final remotes = Area(
  'Remotes',
  Ic.server,
  '/config/remote',
  subtitle: 'Other backup servers to copy from or to',
  item: '/config/remote/{name}',
  line: (j) => dots([
    '${j.str('host')}${j.integer('port') > 0 ? ':${j.integer('port')}' : ''}',
    j.str('auth-id'),
    first(j.str('comment')),
  ]),
  create: FormPlan(
    note: 'For an API token: its full name as the sign-in, like sync@pbs!copy, and its secret as the password',
    groups: const [
      FormGroup('Server', ['name', 'host', 'port', 'fingerprint']),
      FormGroup('Sign-in', ['auth-id', 'password']),
      FormGroup('About it', ['comment', 'use-node-proxy']),
    ],
    tweaks: {'auth-id': (f) => f.copyWith(label: 'User or token')},
  ),
  createLabel: 'Add remote',
  empty: 'No other servers yet',
  children: [
    Area(
      'Its datastores',
      Ic.database,
      '/config/remote/{name}/scan',
      reads: false,
      idKey: 'store',
      line: (j) => first(j.str('comment')),
      state: (j) => j.str('maintenance').isEmpty ? null : (j.str('maintenance'), Tone.warning),
      empty: 'It shows no datastores to this account',
      children: [
        Area(
          'Groups',
          Ic.boxes,
          '/config/remote/{name}/scan/{store}/groups',
          reads: false,
          name: (j) => '${typeWord(j.str('backup-type'))} ${j.str('backup-id')}',
          line: (j) => dots(['${j.integer('backup-count')} backups', when(j, 'last-backup'), j.str('owner')]),
          empty: 'No backups',
        ),
      ],
    ),
  ],
  deleteText: (_) => 'Only the entry is removed. A sync job that uses it has to go first',
);

final s3Endpoints = Area(
  'S3 endpoints',
  Ic.cloud,
  '/config/s3',
  subtitle: 'Object storage to keep datastores in',
  item: '/config/s3/{id}',
  line: (j) => dots([j.str('endpoint'), j.str('region')]),
  create: FormPlan(
    note: 'An address can hold {{bucket}} and {{region}}, which the server fills in',
    groups: const [
      FormGroup('Endpoint', ['id', 'endpoint', 'port', 'region', 'path-style']),
      FormGroup('Keys', ['access-key', 'secret-key', 'fingerprint']),
      FormGroup('Speed', [
        'rate-in',
        'burst-in',
        'rate-out',
        'burst-out',
        'limit-active-requests',
        'limit-passive-requests',
      ], open: false),
    ],
    tweaks: {
      'secret-key': (f) => f.copyWith(secret: true),
      'path-style': (f) => f.copyWith(label: 'Bucket in the path', help: 'What most self-hosted ones want'),
    },
  ),
  createLabel: 'Add endpoint',
  empty: 'No object storage yet',
  steps: [
    const AreaStep(
      'Check access',
      Ic.circleCheck,
      'PUT',
      '/admin/s3/{s3-endpoint-id}/check',
      plan: FormPlan(note: 'Writes a small test object into the bucket'),
      done: 'The bucket can be used',
      submit: 'Check',
      primary: true,
    ),
    const AreaStep(
      'Reset the counters',
      Ic.rotateCcw,
      'PUT',
      '/admin/s3/{s3-endpoint-id}/reset-counters',
      plan: FormPlan(),
      submit: 'Reset',
    ),
  ],
  placeOf: (j) => {'s3-endpoint-id': j.str('id')},
  children: [
    const Area(
      'Buckets',
      Ic.archive,
      '/config/s3/{id}/list-buckets',
      reads: false,
      empty: 'It shows no buckets to this key',
    ),
  ],
  deleteText: (_) => 'Only the entry is removed. What is in the bucket stays',
);

final encryptionKeys = Area(
  'Encryption keys',
  Ic.keyRound,
  '/config/encryption-keys',
  subtitle: 'For sync jobs that encrypt',
  item: '/config/encryption-keys/{id}',
  reads: false,
  edits: false,
  query: const {'include-archived': 1},
  line: (j) => dots([j.str('fingerprint'), when(j, 'created')]),
  state: (j) => j.has('archived-at') ? ('Archived', Tone.idle) : ('In use', Tone.success),
  create: const FormPlan(
    note:
        'Leave the key empty and the server makes one. It can’t be read back from here, so keep a copy from the server: '
        'without it the backups are lost with the server',
  ),
  createLabel: 'Add key',
  empty: 'No keys',
  steps: [
    AreaStep(
      'Archive',
      Ic.archive,
      'POST',
      '/config/encryption-keys/{id}',
      confirm: (_) => 'It still opens old backups and no longer encrypts new ones',
      when: (j) => !j.has('archived-at'),
    ),
    AreaStep('Use again', Ic.archiveRestore, 'POST', '/config/encryption-keys/{id}', when: (j) => j.has('archived-at')),
  ],
  deleteText: (_) =>
      'Every backup encrypted with it can no longer be read, unless a copy of the key exists somewhere else. Archiving '
      'it is the safer choice',
  typedDelete: true,
);

final trafficControl = Area(
  'Traffic control',
  Ic.gauge,
  '/admin/traffic-control',
  subtitle: 'Limit the speed by network, user and time',
  item: '/config/traffic-control/{name}',
  createPath: '/config/traffic-control',
  line: (j) => dots([
    if (j.str('rate-in').isNotEmpty) 'in ${j.str('rate-in')}/s, now ${Fmt.bytes(j.number('cur-rate-in'))}/s',
    if (j.str('rate-out').isNotEmpty) 'out ${j.str('rate-out')}/s, now ${Fmt.bytes(j.number('cur-rate-out'))}/s',
    j.strs('network').join(', '),
    j.strs('timeframe').join(', '),
  ]),
  create: FormPlan(
    groups: const [
      FormGroup('Limit', ['name', 'rate-in', 'burst-in', 'rate-out', 'burst-out']),
      FormGroup('For', ['network', 'users', 'timeframe']),
      FormGroup('About it', ['comment']),
    ],
    tweaks: {
      'network': (f) => f.copyWith(help: '0.0.0.0/0 and ::/0 stand for every network'),
      'rate-in': (f) => f.copyWith(label: 'Speed in', help: 'Per second, like 20 MiB'),
      'rate-out': (f) => f.copyWith(label: 'Speed out', help: 'Per second, like 20 MiB'),
      'burst-in': (f) => f.copyWith(label: 'Burst in'),
      'burst-out': (f) => f.copyWith(label: 'Burst out'),
      'timeframe': (f) => f.copyWith(help: 'Like mon..fri 08:00-17:30. Empty for always'),
    },
  ),
  preset: const {
    'network': ['0.0.0.0/0', '::/0'],
  },
  createLabel: 'Add limit',
  empty: 'No limits',
  deleteText: (_) => 'Backups run at full speed again',
);

Area _metrics(String kind, String title) => Area(
  title,
  Ic.chartLine,
  '/config/metrics/$kind',
  item: '/config/metrics/$kind/{name}',
  line: (j) => dots([j.str('url', j.str('host')), first(j.str('comment'))]),
  state: (j) => onOff(j, enable: 'enable'),
  create: const FormPlan(),
  createLabel: 'Add server',
  empty: 'Figures aren’t sent anywhere',
);

final List<(String, List<Entry>)> configGroups = [
  (
    'Access',
    [
      pbsUsers,
      aclArea(),
      roles(editable: false),
      pbsRealms,
      const Area(
        'WebAuthn',
        Ic.fingerprint,
        '/config/access/tfa/webauthn',
        single: true,
        subtitle: 'The address passkeys and security keys belong to',
        note: 'Changing the ID or the name makes every key that is set up stop working',
      ),
    ],
  ),
  ('Other systems', [remotes, s3Endpoints, encryptionKeys, trafficControl]),
  ('Notifications', [notificationTargets('/config/notifications'), notificationMatchers('/config/notifications')]),
  ('Certificates', [acmeAccounts('/config/acme'), acmePlugins('/config/acme')]),
  ('Metric servers', [_metrics('influxdb-http', 'InfluxDB over HTTP'), _metrics('influxdb-udp', 'InfluxDB over UDP')]),
];
