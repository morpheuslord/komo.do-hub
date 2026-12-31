import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/area.dart';
import '../forms/form_model.dart';
import '../ui/notes_screen.dart';
import 'consoles.dart';
import 'host_pages.dart';
import 'more_pages.dart';
import 'proxmox_client.dart';
import 'tasks/task_screen.dart';
import 'words.dart';

/// Everything about the machine itself, which all three products have in the
/// same places under `/nodes/{node}`.

const _n = '/nodes/{node}';

final services = Area(
  'Services',
  Ic.cog,
  '$_n/services',
  item: '$_n/services/{service}',
  idKey: 'service',
  reads: false,
  name: (j) => j.str('name'),
  line: (j) => j.str('desc'),
  state: (j) => switch (j.str('state')) {
    'running' => ('Running', Tone.success),
    'exited' when j.str('active-state') == 'active' => ('Done', Tone.success),
    'failed' => ('Failed', Tone.danger),
    _ when j.str('unit-state') == 'not-found' => ('Not installed', Tone.idle),
    _ => ('Stopped', Tone.idle),
  },
  order: (a, b) {
    int rank(J j) => j.str('unit-state') == 'not-found' ? 1 : 0;
    return rank(a) != rank(b) ? rank(a) - rank(b) : a.str('name').compareTo(b.str('name'));
  },
  steps: [
    const AreaStep('Start', Ic.play, 'POST', '$_n/services/{service}/start'),
    AreaStep(
      'Restart',
      Ic.rotateCw,
      'POST',
      '$_n/services/{service}/restart',
      confirm: (_) =>
          'The service is away for a moment. The app loses the connection when it is the one that serves it',
    ),
    const AreaStep('Reload', Ic.refreshCw, 'POST', '$_n/services/{service}/reload'),
    AreaStep(
      'Stop',
      Ic.square,
      'POST',
      '$_n/services/{service}/stop',
      confirm: (_) => 'The service stays off until you start it. Stopping the one that serves the app locks you out',
      destructive: true,
      // The server refuses to stop these, or could never be reached again.
      when: (j) => !const {
        'proxmox-backup',
        'proxmox-backup-proxy',
        'proxmox-datacenter-api',
        'proxmox-datacenter-privileged-api',
        'pveproxy',
        'pvedaemon',
        'pve-cluster',
      }.contains(j.str('service')),
    ),
  ],
  children: [PageEntry('Log', Ic.scrollText, (s, p) => JournalScreen(system: s, node: p['node']!, unit: p['service']))],
);

const _networkTypes = {
  'bridge': 'Linux bridge',
  'bond': 'Linux bond',
  'vlan': 'Linux VLAN',
  'OVSBridge': 'OVS bridge',
  'OVSBond': 'OVS bond',
  'OVSIntPort': 'OVS internal port',
};

Area network(ProxmoxProduct product) => Area(
  'Network',
  Ic.network,
  '$_n/network',
  item: '$_n/network/{iface}',
  idKey: product == ProxmoxProduct.pve ? 'iface' : 'name',
  name: (j) => j.str('iface', j.str('name')),
  line: (j) => dots([
    _networkTypes[j.str('type')] ?? j.str('type'),
    j.str('cidr'),
    j.str('cidr6'),
    if (j.str('gateway').isNotEmpty) 'gateway ${j.str('gateway')}',
    if (j.str('bridge_ports').isNotEmpty)
      'ports ${j.str('bridge_ports')}'
    else if (j.strs('bridge_ports').isNotEmpty)
      'ports ${j.strs('bridge_ports').join(' ')}',
    if (j.str('slaves').isNotEmpty) j.str('slaves') else if (j.strs('slaves').isNotEmpty) j.strs('slaves').join(' '),
    j.str('comments').trim(),
  ]),
  state: (j) => flag(j, 'active') ? ('Active', Tone.success) : ('Not active', Tone.idle),
  types: product == ProxmoxProduct.pve
      ? _networkTypes
      : const {'bridge': 'Linux bridge', 'bond': 'Linux bond', 'vlan': 'Linux VLAN'},
  create: const FormPlan(
    groups: [
      FormGroup('Interface', [
        'iface', 'cidr', 'gateway', 'cidr6', 'gateway6', 'autostart', 'bridge_ports', 'bridge_vlan_aware', //
        'bond_mode', 'slaves', 'bond-primary', 'bond_xmit_hash_policy', 'vlan-raw-device', 'vlan-id', 'ovs_ports',
        'ovs_bridge', 'ovs_bonds', 'ovs_tag', 'ovs_options', 'comments', 'mtu',
      ]),
    ],
  ),
  // An address that isn't sent again is taken off the interface.
  whole: true,
  createLabel: 'Add',
  deleteText: (_) => 'It is gone once you apply the changes. Guests on it lose their network',
);

Area hostDns = const Area('DNS', Ic.globe, '$_n/dns', single: true, whole: true);

Area hostTime = Area(
  'Time',
  Ic.clock,
  '$_n/time',
  single: true,
  subtitle: 'The time zone jobs run in',
  shown: {
    // Both count as if the clock of the server were UTC.
    'localtime': (v, _) =>
        v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000, isUtc: true).toString().substring(0, 19) : '',
  },
);

Area certificates(ProxmoxProduct product) {
  final custom = switch (product) {
    ProxmoxProduct.pve => '$_n/certificates/custom',
    _ => '$_n/certificates/custom',
  };
  return Area(
    'Certificates',
    Ic.badgeCheck,
    '$_n/certificates/info',
    name: (j) => j.str('filename'),
    line: (j) => dots([j.str('subject'), 'until ${when(j, 'notafter')}']),
    state: (j) {
      final left = DateTime.fromMillisecondsSinceEpoch(j.integer('notafter') * 1000).difference(DateTime.now()).inDays;
      return left < 0
          ? ('Ended', Tone.danger)
          : left < 14
          ? ('Ends in $left days', Tone.warning)
          : ('Valid', Tone.success);
    },
    tools: [
      AreaStep(
        'Use my own certificate',
        Ic.upload,
        'POST',
        custom,
        plan: const FormPlan(note: 'Paste the chain and the key as PEM text'),
        preset: (_) => const {'force': true, 'restart': true},
        submit: 'Use it',
        confirm: (_) => 'The server shows this certificate from now on. The app may ask you to check it',
      ),
      AreaStep(
        'Back to the server’s own',
        Ic.undo2,
        'DELETE',
        custom,
        values: (_) => const {'restart': 1},
        confirm: (_) =>
            'Your certificate is deleted here. The server shows its own, and the app may ask you to check it',
        destructive: true,
      ),
      AreaStep(
        'Order from ACME now',
        Ic.shieldCheck,
        'POST',
        '$_n/certificates/acme/certificate',
        values: (_) => const {'force': 1},
        confirm: (_) => 'A certificate is ordered for the names in this node’s settings. Providers limit how often',
      ),
      const AreaStep('Renew from ACME', Ic.refreshCw, 'PUT', '$_n/certificates/acme/certificate'),
      AreaStep(
        'Revoke the ACME certificate',
        Ic.shieldX,
        'DELETE',
        '$_n/certificates/acme/certificate',
        confirm: (_) => 'The certificate stops being valid everywhere, for good',
        destructive: true,
      ),
    ],
  );
}

final updates = Area(
  'Updates',
  Ic.packageCheck,
  '$_n/apt/update',
  name: (j) => j.str('Package'),
  line: (j) => dots(['${j.str('OldVersion', 'new')} to ${j.str('Version')}', j.str('Origin'), j.str('Title')]),
  empty: 'Everything is up to date',
  tools: [
    const AreaStep('Look for updates', Ic.refreshCw, 'POST', '$_n/apt/update', done: 'Package lists are up to date'),
    AreaStep.open('Install updates', Ic.download, (s, p, _) => upgradeShell(s, p['node'] ?? 'localhost')),
    AreaStep.open(
      'All changelogs',
      Ic.scrollText,
      (s, p, _) => ChangelogsScreen(
        system: s,
        path: '/nodes/${p['node']}/apt/update-changelogs',
        title: 'What the updates change',
      ),
    ),
  ],
  steps: [
    AreaStep.open(
      'What changed',
      Ic.scrollText,
      (s, p, j) => ServerTextScreen(
        system: s,
        path: '/nodes/${p['node']}/apt/changelog',
        query: {'name': j.str('Package'), 'version': j.str('Version')},
        title: j.str('Package'),
      ),
    ),
  ],
);

final aptHistory = Area(
  'Update history',
  Ic.history,
  '$_n/apt/history',
  name: (j) => when(j, 'start-time'),
  line: (j) => dots(['${j.objs('packages').length} packages', j.str('command-line')]),
  state: (j) => j.str('error').isEmpty ? ('Done', Tone.success) : ('Failed', Tone.danger),
  order: (a, b) => b.integer('start-time') - a.integer('start-time'),
  shown: {
    'packages': (_, j) => [
      for (final p in j.objs('packages'))
        '${p.str('action')} ${p.str('package')} ${p.str('old-version').isEmpty ? '' : '${p.str('old-version')} to '}${p.str('new-version')}',
    ].join('\n'),
  },
  empty: 'No updates yet',
  placeOf: (j) => {'start-time': j.str('start-time'), 'start-index': j.str('start-index', '0')},
  children: [
    PageEntry(
      'What changed',
      Ic.scrollText,
      (s, p) => ChangelogsScreen(
        system: s,
        path: '/nodes/${p['node']}/apt/transaction-changelogs',
        query: {'start-time': p['start-time'], 'start-index': p['start-index']},
        title: 'What changed',
      ),
      reads: '$_n/apt/transaction-changelogs',
    ),
    PageEntry(
      'What the terminal showed',
      Ic.terminal,
      (s, p) => ServerTextScreen(
        system: s,
        path: '/nodes/${p['node']}/apt/termlog',
        query: {'start-time': p['start-time'], 'start-index': p['start-index'], 'format': 'plain'},
        title: 'Terminal output',
      ),
      reads: '$_n/apt/termlog',
    ),
  ],
);

final packageVersions = Area(
  'Package versions',
  Ic.package,
  '$_n/apt/versions',
  name: (j) => j.str('Package'),
  // OldVersion is the one that is installed, in every product.
  line: (j) => dots([j.str('OldVersion', j.str('Version')), j.str('Title')]),
  state: (j) => j.str('OldVersion').isNotEmpty || j.str('CurrentState', 'Installed') == 'Installed'
      ? null
      : ('Not installed', Tone.idle),
);

const subscription = Area(
  'Subscription',
  Ic.creditCard,
  '$_n/subscription',
  single: true,
  edits: false,
  subtitle: 'The key for the maker’s support and tested updates',
  tools: [
    AreaStep('Check again', Ic.refreshCw, 'POST', '$_n/subscription', values: _force),
    AreaStep('Enter a key', Ic.key, 'PUT', '$_n/subscription', plan: FormPlan(), submit: 'Save'),
    AreaStep('Remove the key', Ic.trash2, 'DELETE', '$_n/subscription', confirm: _dropKey, destructive: true),
  ],
);

Map<String, Object?> _force(J _) => const {'force': 1};
String _dropKey(J _) => 'The server goes back to having no subscription. The key can be entered again';

final accessLog = Area(
  'Access log',
  Ic.fingerprint,
  '$_n/access-log',
  subtitle: 'Who asked the server for what',
  query: const {'limit': 500},
  listOf: (a) => a is Map ? J.of(a).objs('entries') : jList(a),
  name: (j) => '${j.str('method')} ${j.str('uri').replaceFirst('/api2/json', '')}',
  line: (j) => dots([when(j, 'time'), j.str('client'), j.str('auth-id')]),
  state: (j) => ('${j.integer('status')}', j.integer('status') >= 400 ? Tone.danger : Tone.success),
);

List<(String, List<Entry>)> hostGroups(ProxmoxProduct product) => [
  (
    'System',
    [
      services,
      PageEntry(
        'Network',
        Ic.network,
        (s, p) => NetworkScreen(system: s, area: network(product), place: p),
        reads: '$_n/network',
      ),
      hostDns,
      PageEntry(
        'Hosts file',
        Ic.fileText,
        (s, p) => NotesScreen(
          system: s,
          path: '/nodes/${p['node']}/hosts',
          field: 'data',
          title: '/etc/hosts',
          verb: 'POST',
          clears: false,
          warn: 'A wrong entry for this node’s own name can stop its services from starting',
        ),
        reads: '$_n/hosts',
      ),
      hostTime,
      certificates(product),
      const Area(
        'Node options',
        Ic.settings2,
        '$_n/config',
        single: true,
        subtitle: 'Certificate names, wake on LAN, start delay',
      ),
    ],
  ),
  (
    'Logs',
    [
      PageEntry(
        'Tasks',
        Ic.listChecks,
        (s, p) => TaskListScreen(system: s, path: '/nodes/${p['node']}/tasks'),
        reads: '$_n/tasks',
      ),
      PageEntry(
        'System log',
        Ic.scrollText,
        (s, p) => JournalScreen(system: s, node: p['node']!),
        reads: '$_n/journal',
      ),
      accessLog,
      PageEntry(
        'Requests counted',
        Ic.chartLine,
        (s, p) => AccessStatsScreen(system: s, node: p['node']!),
        subtitle: 'Which accounts and addresses ask most',
        reads: '$_n/access-log/stats',
      ),
      PageEntry(
        'Firewall log',
        Ic.shield,
        (s, p) => ServerTextScreen(
          system: s,
          path: '/nodes/${p['node']}/firewall/log',
          query: const {'limit': 1000},
          title: 'Firewall log',
        ),
        reads: '$_n/firewall/log',
      ),
    ],
  ),
  (
    'Updates',
    [
      updates,
      PageEntry(
        'Repositories',
        Ic.library,
        (s, p) => RepositoriesScreen(system: s, node: p['node']!),
        reads: '$_n/apt/repositories',
      ),
      aptHistory,
      packageVersions,
      subscription,
      PageEntry(
        'System report',
        Ic.clipboardList,
        (s, p) => ServerTextScreen(
          system: s,
          path: '/nodes/${p['node']}/report',
          title: 'System report',
          warn: 'It names your addresses, hosts and drives. Read it before you share it',
        ),
        reads: '$_n/report',
      ),
    ],
  ),
];
