import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import '../proxmox/more_pages.dart';
import '../proxmox/words.dart';
import '../pve/guest_tile.dart';
import '../state/system_api.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'models.dart';
import 'remote_guest_screen.dart';
import 'remote_screen.dart';
import 'remote_settings.dart';

/// What Datacenter Manager keeps itself, across all of its servers.

final folders = Area(
  'Folders',
  Ic.folder,
  '/config/folders',
  subtitle: 'Sort servers, and give permissions on many at once',
  idKey: 'folder',
  reads: false,
  edits: false,
  deletes: false,
  keep: (j, _) => !flag(j, 'ancestor-only'),
  line: (j) => first(j.str('comment')),
  create: FormPlan(
    tweaks: {'folder': (f) => f.copyWith(help: 'Up to three deep, like europe/berlin')},
    pickers: {'folder': (_) async => const []},
  ),
  createLabel: 'Add folder',
  placeOf: (j) => {'folder': j.str('folder')},
  steps: [
    AreaStep(
      'Move servers here',
      Ic.folderInput,
      'PUT',
      '/config/folders',
      plan: FormPlan(
        note: 'What people may do with a server also comes from its folder, so moving it can change that',
        groups: const [
          FormGroup('Servers', ['remotes']),
        ],
        rest: false,
        pickers: {
          'remotes': (s) async => [
            for (final r in jList(await s.client.get('/remotes/remote')))
              Choice(r.str('id'), detail: r.str('folder').isEmpty ? null : 'In ${r.str('folder')}'),
          ],
        },
      ),
      values: (j) => {'folder': j.str('folder')},
      submit: 'Move',
      primary: true,
    ),
    AreaStep(
      'Edit the comment',
      Ic.pencil,
      'PUT',
      '/config/folders',
      plan: const FormPlan(
        groups: [
          FormGroup('', ['comment']),
        ],
        rest: false,
      ),
      values: (j) => {'folder': j.str('folder')},
      preset: (j) => {'comment': j.str('comment')},
      submit: 'Save',
    ),
    AreaStep(
      'Remove',
      Ic.trash2,
      'DELETE',
      '/config/folders',
      values: (j) => {'folder': j.str('folder')},
      confirm: (_) => 'It has to be empty. Its notes and the permissions given on it go too',
      destructive: true,
    ),
  ],
  children: [
    PageEntry(
      'Notes',
      Ic.notebookPen,
      (s, p) => NotesScreen(
        system: s,
        path: '/config/folders/notes',
        query: {'folder': p['folder']},
        extra: {'folder': p['folder']},
        field: 'notes',
      ),
    ),
    PageEntry('What is in it', Ic.boxes, (s, p) => WithinScreen(system: s, title: p['folder']!, folder: p['folder'])),
  ],
  empty: 'No folders yet',
);

final views = Area(
  'Views',
  Ic.eye,
  '/config/views',
  subtitle: 'A picked part of everything, to look at or to share',
  item: '/config/views/{id}',
  line: (j) => dots([
    flag(j, 'include-all') ? 'Everything' : '${j.strs('include').length} rules',
    if (j.strs('exclude').isNotEmpty) '${j.strs('exclude').length} left out',
    j.str('source-folder'),
    first(j.str('comment')),
  ]),
  create: FormPlan(
    note:
        'A rule is a kind and a value, like remote=home, tag=web, resource-pool=lab, resource-type=qemu or '
        'resource-id=remote/home/guest/100. What is left out wins over what is taken in',
    groups: const [
      FormGroup('View', ['id', 'comment']),
      FormGroup('What it shows', ['include-all', 'include', 'exclude', 'source-folder']),
    ],
    hidden: const {'layout', 'digest'},
    tweaks: {
      'include-all': (f) => f.copyWith(label: 'Start from everything'),
      'include': (f) => f.copyWith(label: 'Take in'),
      'exclude': (f) => f.copyWith(label: 'Leave out'),
      'source-folder': (f) => f.copyWith(label: 'Only from this folder'),
    },
    pickers: {'source-folder': pickFolder, 'id': (_) async => const []},
  ),
  createLabel: 'Add view',
  hidden: const {'layout'},
  children: [PageEntry('What it shows', Ic.boxes, (s, p) => WithinScreen(system: s, title: p['id']!, view: p['id']))],
  deleteText: (_) => 'Only the view goes, with the permissions given on it. No server or guest is touched',
  empty: 'No views yet',
);

/// The servers and guests in a folder or a view.
class WithinScreen extends ConsumerWidget {
  const WithinScreen({super.key, required this.system, required this.title, this.folder, this.view});

  final String system;
  final String title;
  final String? folder;
  final String? view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = {'folder': ?folder, 'view': ?view};
    final value = watchGet(ref, system, '/resources/list', query);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/resources/list', query),
        builder: (context, data) {
          final remotes = readRemotes(list: data);
          final empty = remotes.every((r) => r.resources.all.isEmpty && r.error.isEmpty);
          return ListView(
            padding: pagePadding,
            children: [
              if (empty) const EmptyState(icon: Ic.boxes, title: 'Nothing in it'),
              for (final r in remotes)
                if (r.resources.all.isNotEmpty || r.error.isNotEmpty) ...[
                  PageHeader(
                    r.name,
                    trailing: TextButton(
                      onPressed: () => openPage<void>(context, RemoteScreen(system: system, name: r.name)),
                      child: const Text('Open'),
                    ),
                  ),
                  if (r.error.isNotEmpty) InlineNotice(r.error, tone: NoticeTone.danger),
                  for (final g in r.guests)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GuestTile(
                        system: system,
                        guest: g,
                        showNode: true,
                        open: (c, g) => openRemoteGuest(c, system, g),
                      ),
                    ),
                  for (final d in r.datastores)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: RemoteStoreTile(system: system, r: r, d: d),
                    ),
                ],
            ],
          );
        },
      ),
    );
  }
}

/// Which nodes have updates waiting.
final updatesOverview = Area(
  'Updates of every server',
  Ic.packageCheck,
  '/remotes/updates/summary',
  listOf: (a) => [
    for (final r in J.of(a).obj('remotes').raw.entries)
      if (J.of(r.value) case final remote)
        if (remote.obj('nodes').raw.isEmpty)
          J({
            'remote': r.key,
            'kind': remote.str('remote-type'),
            'status': remote.str('status'),
            'why': remote.str('status-message'),
          })
        else
          for (final n in remote.obj('nodes').raw.entries)
            J({...J.of(n.value).raw, 'remote': r.key, 'node': n.key, 'kind': remote.str('remote-type')}),
  ],
  idOf: (j) => '${j.str('remote')}/${j.str('node')}',
  name: (j) => dots([j.str('remote'), if (j.str('node') != 'localhost') j.str('node')]),
  line: (j) => dots([
    if (j.str('node').isEmpty) j.str('why', 'Not looked at yet'),
    _repos[j.str('repository-status')],
    if (j.obj('kernel').str('newer').isNotEmpty) 'a newer kernel waits for a reboot',
    if (j.integer('last-refresh') > 0) 'read ${Fmt.ago(j.integer('last-refresh') * 1000)}',
  ]),
  state: (j) => switch (j.str('status')) {
    'success' when j.integer('number-of-updates') == 0 => ('Up to date', Tone.success),
    'success' => ('${j.integer('number-of-updates')} updates', Tone.warning),
    'error' => ('Can’t be read', Tone.danger),
    _ => ('Unknown', Tone.idle),
  },
  open: (s, p, j) => j.str('node').isEmpty
      ? RemoteScreen(system: s, name: j.str('remote'))
      : MenuScreen(
          system: s,
          title: dots([j.str('remote'), if (j.str('node') != 'localhost') j.str('node')]),
          groups: [('Updates', remoteUpdates('/${j.str('kind')}/remotes/{remote}/nodes/{node}'))],
          place: {'remote': j.str('remote'), 'node': j.str('node')},
        ),
  tools: const [
    AreaStep('Look for updates everywhere', Ic.refreshCw, 'POST', '/remotes/updates/refresh', done: 'Read again'),
  ],
  empty: 'No servers yet',
);

const _repos = {
  'non-production-ready': 'test packages',
  'missing-subscription-for-enterprise': 'enterprise packages without a subscription',
  'no-product-repository': 'no package source set up',
  'error': 'package sources with an error',
};

/// Whether each firewall is on, for every server.
final firewallOverview = Area(
  'Firewalls',
  Ic.shield,
  '/pve/firewall/status',
  subtitle: 'On or off on each cluster, node and guest',
  idKey: 'remote',
  line: (j) => dots([
    '${j.objs('nodes').where((n) => flag(n.obj('status'), 'enabled')).length} of ${j.objs('nodes').length} nodes on',
    '${[for (final n in j.objs('nodes')) ...n.objs('guests')].where((g) => flag(g.obj('status'), 'enabled')).length} guests on',
  ]),
  state: (j) => flag(j.obj('status'), 'enabled') ? ('On', Tone.success) : ('Off', Tone.idle),
  open: (s, p, j) => FirewallOverviewScreen(system: s, remote: j.str('remote')),
  empty: 'No Proxmox VE server',
);

/// The firewall of a cluster, its nodes and its guests.
class FirewallOverviewScreen extends ConsumerWidget {
  const FirewallOverviewScreen({super.key, required this.system, required this.remote});

  final String system;
  final String remote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/pve/remotes/${Uri.encodeComponent(remote)}/firewall/status';
    final value = watchGet(ref, system, path);
    const tpl = '/pve/remotes/{remote}';
    LinkRow row(IconData icon, String title, J s, String base, Place place) {
      final on = flag(s, 'enabled');
      return LinkRow(
        icon,
        title,
        () => openPage<void>(
          context,
          MenuScreen(
            system: system,
            title: title,
            place: place,
            groups: [
              (
                'Firewall',
                [
                  Area('Settings', Ic.shieldCheck, '$base/firewall/options', single: true),
                  remoteRules('$base/firewall/rules'),
                ],
              ),
            ],
          ),
        ),
        subtitle: '${s.integer('active')} of ${s.integer('all')} rules on',
        trailing: on ? 'On' : 'Off',
        tone: on ? Tone.success : null,
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('Firewall of $remote')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final j = J.of(data);
          return ListView(
            padding: pagePadding,
            children: [
              LinkPanel([
                row(Ic.network, 'Whole cluster', j.obj('status'), tpl, {'remote': remote}),
              ]),
              for (final n in j.objs('nodes')) ...[
                PageHeader(n.str('node')),
                LinkPanel([
                  row(Ic.server, n.str('node'), n.obj('status'), '$tpl/nodes/{node}', {
                    'remote': remote,
                    'node': n.str('node'),
                  }),
                  for (final g in n.objs('guests'))
                    row(
                      g.str('kind') == 'lxc' ? Ic.container : Ic.monitor,
                      g.str('name'),
                      g.obj('status'),
                      '$tpl/${g.str('kind')}/{vmid}',
                      {'remote': remote, 'vmid': '${g.integer('vmid')}'},
                    ),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

// Subscriptions -------------------------------------------------------------

(String, Tone) _keyState(J j) => switch (j.str('status')) {
  'active' => ('Active', Tone.success),
  'new' => ('New', Tone.idle),
  'notfound' => ('None', Tone.idle),
  'expired' => ('Ended', Tone.danger),
  'suspended' => ('Suspended', Tone.warning),
  'invalid' => ('Not valid', Tone.danger),
  final s => (s, Tone.idle),
};

/// A key without most of its middle: enough to tell two apart.
String _shortKey(String key) =>
    key.length < 10 ? key : '${key.substring(0, key.length - 7)}…${key.substring(key.length - 3)}';

const _keys = '/subscriptions/keys';

final subscriptionKeys = Area(
  'Subscription keys',
  Ic.key,
  _keys,
  subtitle: 'Keep them in one place and hand them out',
  item: '$_keys/{key}',
  edits: false,
  name: (j) => _shortKey(j.str('key')),
  line: (j) => dots([
    j.str('product-name'),
    j.str('level'),
    j.str('node').isEmpty ? 'not used' : 'for ${j.str('remote')} ${j.str('node')}',
    if (flag(j, 'pending-clear')) 'to be taken off',
    if (j.str('next-due-date').isNotEmpty) 'until ${j.str('next-due-date')}',
  ]),
  state: _keyState,
  create: const FormPlan(hidden: {'digest'}, note: 'Several at once are fine'),
  createLabel: 'Add keys',
  tools: [
    AreaStep(
      'Send the changes to the servers',
      Ic.send,
      'POST',
      '/subscriptions/apply-pending',
      confirm: (_) => 'Every change that waits is made on the servers now',
    ),
    AreaStep(
      'Forget the changes that wait',
      Ic.undo2,
      'POST',
      '/subscriptions/clear-pending',
      confirm: (_) => 'Nothing was sent to the servers yet, so they stay as they are',
      destructive: true,
    ),
    AreaStep(
      'Take in the keys servers have',
      Ic.download,
      'POST',
      '/subscriptions/adopt-all',
      confirm: (_) => 'Keys that servers already use are listed here too. Nothing changes on the servers',
    ),
    AreaStep.open('Share them out', Ic.shuffle, (s, p, _) => AutoAssignScreen(system: s)),
  ],
  steps: [
    AreaStep(
      'Give it to a node',
      Ic.server,
      'POST',
      '$_keys/{key}/assignment',
      plan: const FormPlan(
        groups: [
          FormGroup('Node', ['remote', 'node']),
        ],
        hidden: {'digest'},
      ),
      submit: 'Give',
      done: 'It is sent with the other changes',
      primary: true,
      when: (j) => j.str('node').isEmpty,
    ),
    AreaStep(
      'Take the node away again',
      Ic.undo2,
      'DELETE',
      '$_keys/{key}/assignment',
      confirm: (_) => 'Only here. To take a key off a server, do that from the node',
      when: (j) => j.str('node').isNotEmpty,
    ),
  ],
  deleteText: (_) => 'It leaves this list. A key that a server uses has to be taken off there first',
  empty: 'No keys yet',
);

final subscriptionNodes = Area(
  'Subscriptions of each node',
  Ic.creditCard,
  '/subscriptions/node-status',
  idOf: (j) => '${j.str('remote')}/${j.str('node')}',
  name: (j) => dots([j.str('remote'), if (j.str('node') != 'localhost') j.str('node')]),
  line: (j) => dots([
    if (j.str('level') != 'None') j.str('level'),
    if (j.integer('sockets') > 0) '${j.integer('sockets')} ${j.integer('sockets') == 1 ? 'socket' : 'sockets'}',
    if (j.str('assigned-key').isNotEmpty && j.str('assigned-key') != j.str('current-key')) 'a key waits to be sent',
    if (flag(j, 'pending-clear')) 'its key waits to be taken off',
  ]),
  state: _keyState,
  shown: {'assigned-key': (v, _) => _shortKey('$v'), 'current-key': (v, _) => _shortKey('$v')},
  steps: [
    AreaStep(
      'Check with the shop',
      Ic.refreshCw,
      'POST',
      '/subscriptions/check',
      values: (j) => {'remote': j.str('remote'), 'node': j.str('node')},
      done: 'Checked',
    ),
    AreaStep(
      'Take the key in here',
      Ic.download,
      'POST',
      '/subscriptions/adopt-key',
      values: (j) => {'remote': j.str('remote'), 'node': j.str('node')},
      when: (j) => j.str('current-key').isNotEmpty && j.str('assigned-key').isEmpty,
    ),
    AreaStep(
      'Take the key off',
      Ic.trash2,
      'POST',
      '/subscriptions/queue-clear',
      values: (j) => {'remote': j.str('remote'), 'node': j.str('node')},
      confirm: (_) =>
          'The node loses its subscription once the changes are sent. The key stays in the list for another one',
      destructive: true,
      when: (j) => j.str('current-key').isNotEmpty && !flag(j, 'pending-clear'),
    ),
    AreaStep(
      'Undo the change that waits',
      Ic.undo2,
      'POST',
      '/subscriptions/revert-pending-clear',
      values: (j) => {'remote': j.str('remote'), 'node': j.str('node')},
      when: (j) => flag(j, 'pending-clear'),
    ),
  ],
  empty: 'No servers yet',
);

/// Which free key would go to which node, before it is done.
class AutoAssignScreen extends ConsumerStatefulWidget {
  const AutoAssignScreen({super.key, required this.system});

  final String system;

  @override
  ConsumerState<AutoAssignScreen> createState() => _AutoAssignScreenState();
}

class _AutoAssignScreenState extends ConsumerState<AutoAssignScreen> {
  J? _plan;

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final rows = plan?.objs('assignments') ?? const <J>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Share out the free keys')),
      body: ListView(
        padding: pagePadding,
        children: [
          if (plan == null) ...[
            const Text('The manager looks for a node that fits each free key. Nothing is changed by looking.'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => runCall(
                context,
                system: widget.system,
                verb: 'POST',
                path: '/subscriptions/auto-assign',
                label: 'Look for nodes',
                onAnswer: (a) => setState(() => _plan = J.of(a)),
              ),
              child: const Text('Look for nodes'),
            ),
          ] else if (rows.isEmpty)
            const EmptyState(
              icon: Ic.key,
              title: 'Nothing to share out',
              message: 'No free key fits a node without one',
            )
          else ...[
            FactsPanel([
              for (final r in rows) (_shortKey(r.str('key')), dots([r.str('remote'), r.str('node')])),
            ]),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                final ok = await runCall(
                  context,
                  system: widget.system,
                  verb: 'POST',
                  path: '/subscriptions/bulk-assign',
                  values: {'proposal': plan.raw},
                  label: 'Share out ${rows.length} keys',
                  confirm: 'They are sent to the servers once you send the changes',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
              child: const Text('Share them out like this'),
            ),
          ],
        ],
      ),
    );
  }
}

// Networks across servers ---------------------------------------------------

List<J> _flat(Object? a, String key) => [
  for (final j in jList(a)) J({...j.obj(key).raw, 'remote': j.str('remote')}),
];

/// `home:evpn1` as one entry of a list of servers with a part of each.
Map<String, Object?> _pairs(Map<String, Object?> values, String part) => {
  ...values,
  for (final k in const ['vrf-vxlan', 'tag'])
    if (values[k] != null) k: int.tryParse('${values[k]}') ?? values[k],
  if (values['remotes'] case final List<dynamic> all)
    'remotes': [
      for (final v in all)
        if ('$v'.split(':') case [final r, ...final rest]) {'remote': r.trim(), part: rest.join(':').trim()},
    ],
};

NodeRowsScreen _onNodes(
  String system,
  Place p,
  String title,
  String path,
  String heading,
  (String, String) Function(J) words,
) {
  final nodes = '/pve/remotes/${Uri.encodeComponent(p['remote']!)}/nodes';
  return NodeRowsScreen(system: system, title: title, nodes: nodes, base: nodes, parts: [(heading, path, words)]);
}

final sdnZones = Area(
  'Zones',
  Ic.network,
  '/sdn/zones',
  listOf: (a) => _flat(a, 'zone'),
  idOf: (j) => '${j.str('remote')}/${j.str('zone')}',
  name: (j) => j.str('zone'),
  line: (j) => dots([j.str('remote'), j.str('type'), if (j.has('vrf-vxlan')) 'VRF ${j.integer('vrf-vxlan')}']),
  state: (j) => j.str('state').isEmpty ? null : ('Waits to be applied', Tone.warning),
  create: FormPlan(
    note:
        'An EVPN zone is made on each server you name, and every network change that waits there is applied with it, also '
        'those of others',
    tweaks: {
      'vrf-vxlan': (f) => f.copyWith(label: 'VRF number', optional: false),
      'remotes': (f) => f.copyWith(label: 'Servers', help: 'Each with its EVPN controller, like home:evpn1'),
    },
    pickers: {
      'remotes': (s) async => [
        for (final c in _flat(await s.client.get('/sdn/controllers', query: const {'ty': 'evpn'}), 'controller'))
          Choice('${c.str('remote')}:${c.str('controller')}', label: '${c.str('remote')}, ${c.str('controller')}'),
      ],
    },
  ),
  createLabel: 'Add EVPN zone',
  prepare: (v) => _pairs(v, 'controller'),
  placeOf: (j) => {'remote': j.str('remote'), 'zone': j.str('zone')},
  children: [
    PageEntry(
      'Routes on the nodes now',
      Ic.activity,
      (s, p) =>
          _onNodes(s, p, p['zone']!, '/sdn/zones/${Uri.encodeComponent(p['zone']!)}/ip-vrf', 'routes', routeWords),
      reads: '/pve/remotes/{remote}/nodes/{node}/sdn/zones/{zone}/ip-vrf',
    ),
  ],
  empty: 'No zones on any server',
);

final sdnVnets = Area(
  'VNets',
  Ic.cable,
  '/sdn/vnets',
  listOf: (a) => _flat(a, 'vnet'),
  idOf: (j) => '${j.str('remote')}/${j.str('vnet')}',
  name: (j) => j.str('vnet'),
  line: (j) =>
      dots([j.str('remote'), 'zone ${j.str('zone')}', if (j.has('tag')) 'tag ${j.integer('tag')}', j.str('alias')]),
  create: FormPlan(
    note: 'Every network change that waits on these servers is applied with it, also those of others',
    tweaks: {
      'tag': (f) => f.copyWith(optional: false),
      'remotes': (f) => f.copyWith(label: 'Servers', help: 'Each with its zone, like home:zone1'),
    },
    pickers: {
      'remotes': (s) async => [
        for (final z in _flat(await s.client.get('/sdn/zones', query: const {'ty': 'evpn'}), 'zone'))
          Choice('${z.str('remote')}:${z.str('zone')}', label: '${z.str('remote')}, ${z.str('zone')}'),
      ],
    },
  ),
  createLabel: 'Add VNet',
  prepare: (v) => _pairs(v, 'zone'),
  placeOf: (j) => {'remote': j.str('remote'), 'vnet': j.str('vnet')},
  children: [
    PageEntry(
      'Addresses learned',
      Ic.activity,
      (s, p) =>
          _onNodes(s, p, p['vnet']!, '/sdn/vnets/${Uri.encodeComponent(p['vnet']!)}/mac-vrf', 'addresses', macWords),
      reads: '/pve/remotes/{remote}/nodes/{node}/sdn/vnets/{vnet}/mac-vrf',
    ),
  ],
  empty: 'No virtual networks on any server',
);

final sdnControllers = Area(
  'Controllers',
  Ic.route,
  '/sdn/controllers',
  listOf: (a) => _flat(a, 'controller'),
  idOf: (j) => '${j.str('remote')}/${j.str('controller')}',
  name: (j) => j.str('controller'),
  line: (j) => dots([j.str('remote'), j.str('type'), if (j.has('asn')) 'ASN ${j.integer('asn')}']),
  empty: 'No controllers on any server',
);

// Ceph ----------------------------------------------------------------------

const _ceph = '/ceph/clusters/{cluster}';

(String, Tone) _health(String h) => switch (h.replaceFirst('HEALTH_', '').toUpperCase()) {
  'OK' => ('Healthy', Tone.success),
  'WARN' => ('Warnings', Tone.warning),
  'ERR' => ('Errors', Tone.danger),
  _ => ('Unknown', Tone.idle),
};

Area _daemons(String title, String kind, IconData icon) => Area(
  title,
  icon,
  '$_ceph/$kind',
  name: (j) => j.str('name'),
  line: (j) => dots([j.str('host'), j.str('ceph_version_short'), j.str('fs_name')]),
  state: (j) => switch (j.str('state')) {
    'running' || 'active' || 'leader' || 'peon' => ('Running', Tone.success),
    'standby' => ('Standby', Tone.idle),
    '' when flag(j, 'quorum') => ('In the vote', Tone.success),
    '' => ('Unknown', Tone.idle),
    final s when s.startsWith('up') => (s, Tone.success),
    final s => (s, Tone.danger),
  },
  reads: false,
  edits: false,
  deletes: false,
);

List<J> _osds(Object? tree) {
  final out = <J>[];
  void walk(Object? node, String host) {
    final j = J.of(node);
    if (j.str('type') == 'osd') out.add(J({...j.raw, 'host': j.str('host', host)}));
    for (final c in j.objs('children')) {
      walk(c.raw, j.str('type') == 'host' ? j.str('name') : host);
    }
  }

  if (tree is List) {
    for (final t in tree) {
      walk(t, '');
    }
  } else {
    walk(J.of(tree).has('root') ? J.of(tree)['root'] : tree, '');
    for (final n in J.of(tree).objs('nodes')) {
      if (n.str('type') == 'osd' && !out.any((o) => o['id'] == n['id'])) out.add(n);
    }
  }
  return out;
}

final cephClusters = Area(
  'Ceph clusters',
  Ic.database,
  '/ceph/clusters',
  subtitle: 'Health, drives, pools and flags',
  idKey: 'cluster',
  item: '$_ceph/summary',
  edits: false,
  deletes: false,
  placeOf: (j) => {'cluster': j.str('cluster', j.str('fsid'))},
  name: (j) => j.str('display-name', j.str('cluster')),
  line: (j) => dots([
    j.str('remote', j.strs('remotes').join(', ')),
    '${j.integer('osds-up')} of ${j.integer('osds-total')} drives up',
    '${Fmt.bytes(j.number('bytes-used'))} of ${Fmt.bytes(j.number('bytes-total'))}',
  ]),
  state: (j) => switch (j.str('state', 'detected')) {
    'unreachable' => ('Can’t be reached', Tone.danger),
    'gone' || 'tombstoned' => ('Gone', Tone.idle),
    _ => _health(j.str('health')),
  },
  shown: {
    'checks': (_, j) => [for (final c in j.objs('checks')) c.str('summary')].join('\n'),
    'pgs-by-state': (_, j) =>
        [for (final p in j.objs('pgs-by-state')) '${p.integer('count')} ${p.str('state-name')}'].join('\n'),
    'members': (_, j) => [
      for (final m in j.objs('members')) dots([m.str('remote'), m.str('node')]),
    ].join('\n'),
  },
  children: [
    _daemons('Monitors', 'mon', Ic.radio),
    _daemons('Managers', 'mgr', Ic.cog),
    _daemons('Metadata servers', 'mds', Ic.folder),
    Area(
      'Drives',
      Ic.hardDrive,
      '$_ceph/osd-tree',
      listOf: _osds,
      idOf: (j) => '${j.integer('id')}',
      name: (j) => j.str('name', 'osd.${j.integer('id')}'),
      line: (j) => dots([
        j.str('host'),
        j.str('device_class'),
        if (j.number('percent_used') > 0) Fmt.percent(j.number('percent_used')),
      ]),
      state: (j) => (
        '${j.str('status', 'unknown')}, ${j.number('reweight', j.number('in')) > 0 ? 'in' : 'out'}',
        j.str('status') == 'up' ? Tone.success : Tone.danger,
      ),
      steps: [
        AreaStep(
          'Take out',
          Ic.logOut,
          'POST',
          '$_ceph/osd/{osdid}/out',
          confirm: (_) =>
              'Its data is copied to the other drives, which takes a while. Too little space there can stop everything',
          destructive: true,
        ),
        const AreaStep('Bring in', Ic.logIn, 'POST', '$_ceph/osd/{osdid}/in', done: 'Data moves onto it'),
      ],
      placeOf: (j) => {'osdid': '${j.integer('id')}'},
      reads: false,
    ),
    Area(
      'Pools',
      Ic.layers,
      '$_ceph/pools',
      name: (j) => j.str('pool_name'),
      line: (j) => dots([
        j.str('type'),
        '${j.integer('size')} copies, works with ${j.integer('min_size')}',
        '${j.integer('pg_num')} groups',
        Fmt.bytes(j.number('bytes_used')),
      ]),
      reads: false,
    ),
    Area(
      'CephFS',
      Ic.folderTree,
      '$_ceph/fs',
      line: (j) => dots([j.str('data_pool'), j.str('metadata_pool')]),
      reads: false,
    ),
    Area(
      'Flags',
      Ic.flag,
      '$_ceph/flags',
      subtitle: 'Hold back repairs while you work on it',
      line: (j) => j.str('description'),
      state: (j) => flag(j, 'value') ? ('On', Tone.warning) : ('Off', Tone.idle),
      steps: [
        AreaStep(
          'Turn on',
          Ic.power,
          'PUT',
          '$_ceph/flags',
          values: (j) => {j.str('name'): true},
          confirm: (j) => j.str('name') == 'pause'
              ? 'Everything that uses this storage stands still until you turn it off again'
              : '${j.str('description')}. Remember to turn it off again',
          when: (j) => !flag(j, 'value'),
        ),
        AreaStep(
          'Turn off',
          Ic.powerOff,
          'PUT',
          '$_ceph/flags',
          values: (j) => {j.str('name'): false},
          when: (j) => flag(j, 'value'),
        ),
      ],
      reads: false,
    ),
  ],
  empty: 'No server has Ceph',
);

// Automatic installation ----------------------------------------------------

final installations = Area(
  'Installations',
  Ic.monitorDown,
  '/auto-install/installations',
  idKey: 'uuid',
  item: '/auto-install/installations/{uuid}',
  reads: false,
  edits: false,
  subtitle: 'Machines that asked for an answer',
  name: (j) =>
      dots([j.obj('info').obj('product').str('fullname', 'Unknown product'), j.obj('post-hook-data').str('fqdn')]),
  line: (j) => dots([when(j, 'received-at'), if (j.str('answer-id').isNotEmpty) 'answer ${j.str('answer-id')}']),
  state: (j) => switch (j.str('status')) {
    'finished' => ('Finished', Tone.success),
    'in-progress' => ('Installing', Tone.busy),
    'answer-sent' => ('Answer sent', Tone.busy),
    'no-answer-found' => ('No answer fits', Tone.danger),
    'installer-outdated' => ('Installer too old', Tone.danger),
    final s => (Fmt.state(s), Tone.idle),
  },
  order: (a, b) => b.integer('received-at') - a.integer('received-at'),
  deleteText: (_) => 'Only this record. The machine stays as it is',
  empty: 'No machine has asked yet',
);

String _lines(Object? map) => map is Map ? [for (final e in map.entries) '${e.key}=${e.value}'].join('\n') : '$map';

Map<String, Object?> _map(Object? text, {bool numbers = false}) => {
  for (final l in '$text'.split(RegExp(numbers ? '[\n,]' : '\n')))
    if (l.contains('='))
      l.substring(0, l.indexOf('=')).trim(): numbers
          ? num.tryParse(l.substring(l.indexOf('=') + 1).trim()) ?? _bool(l.substring(l.indexOf('=') + 1).trim())
          : l.substring(l.indexOf('=') + 1).trim(),
};

Object _bool(String s) => s == 'true'
    ? true
    : s == 'false'
    ? false
    : s;

const _filters = ['target-filter', 'netdev-filter', 'bond-members-filter', 'disk-filter'];

Map<String, Object?> _answer(Map<String, Object?> v) {
  final out = {
    ...v,
    for (final k in _filters)
      if (v[k] != null) k: _map(v[k]),
    if (v['template-counters'] != null) 'template-counters': _map(v['template-counters'], numbers: true),
    if (v['filesystem'] != null) 'filesystem': _map(v['filesystem'], numbers: true),
    if (v['vlan-id'] != null) 'vlan-id': int.tryParse('${v['vlan-id']}') ?? v['vlan-id'],
  };
  return out;
}

const _keyValue = 'One per line, like ID_NET_NAME_MAC=*bc2411*';

final preparedAnswers = Area(
  'Prepared answers',
  Ic.fileCog,
  '/auto-install/prepared',
  subtitle: 'What the installer of a new machine is told',
  item: '/auto-install/prepared/{id}',
  line: (j) => dots([
    if (flag(j, 'is-default')) 'for any machine' else '${j.obj('target-filter').raw.length} rules',
    j.str('fqdn'),
    j.obj('filesystem').str('filesystem'),
  ]),
  state: (j) => flag(j, 'is-default') ? ('Default', Tone.success) : null,
  create: FormPlan(
    note:
        'A machine that starts the installer and gets this answer is installed without asking. Everything on the drives '
        'named here is deleted',
    groups: const [
      FormGroup('Answer', ['id', 'is-default', 'target-filter', 'authorized-tokens']),
      FormGroup('System', [
        'fqdn', 'use-dhcp-fqdn', 'root-password', 'root-ssh-keys', 'mailto', 'country', 'timezone', 'keyboard', //
        'reboot-mode', 'reboot-on-error', 'subscription-key',
      ]),
      FormGroup('Network', [
        'use-dhcp-network', 'cidr', 'gateway', 'dns', 'netdev-filter', 'netif-name-pinning-enabled', 'vlan-id', //
        'bond-enabled', 'bond-mode', 'bond-hash-policy', 'bond-members-filter', 'bond-members-filter-match',
      ]),
      FormGroup('Drives', ['filesystem', 'disk-mode', 'disk-list', 'disk-filter', 'disk-filter-match']),
      FormGroup('Afterwards', ['post-hook-base-url', 'post-hook-cert-fp', 'template-counters'], open: false),
    ],
    hidden: const {'root-password-hashed', 'digest'},
    tweaks: {
      'is-default': (f) => f.copyWith(label: 'For any machine that nothing else fits'),
      'fqdn': (f) => f.copyWith(label: 'Full host name', help: 'Can count: pve{{ installation-nr }}.example.com'),
      'use-dhcp-fqdn': (f) => f.copyWith(label: 'Take the name from DHCP'),
      'use-dhcp-network': (f) => f.copyWith(label: 'Take the address from DHCP'),
      'country': (f) => f.copyWith(help: 'Two letters, like de'),
      'root-password': (f) => f.copyWith(secret: true, help: 'Empty to keep the present one'),
      'filesystem': (f) => f.copyWith(
        kind: FieldKind.props,
        help: 'Sizes in GB',
        parts: const [
          FieldSpec('filesystem', kind: FieldKind.choice, options: ['ext4', 'xfs', 'zfs', 'btrfs'], optional: false),
          FieldSpec(
            'raid',
            kind: FieldKind.choice,
            help: 'For ZFS and BTRFS',
            options: ['raid0', 'raid1', 'raid10', 'raidz-1', 'raidz-2', 'raidz-3'],
          ),
          FieldSpec('hdsize', kind: FieldKind.number, label: 'Use only this much'),
          FieldSpec('swapsize', kind: FieldKind.number, label: 'Swap'),
          FieldSpec('maxroot', kind: FieldKind.number, label: 'System at most'),
          FieldSpec('maxvz', kind: FieldKind.number, label: 'Guest disks at most'),
          FieldSpec('minfree', kind: FieldKind.number, label: 'Leave free'),
          FieldSpec('ashift', kind: FieldKind.integer),
          FieldSpec('compress', kind: FieldKind.text),
          FieldSpec('copies', kind: FieldKind.integer),
        ],
      ),
      'disk-mode': (f) => f.copyWith(
        label: 'Which drives',
        kind: FieldKind.choice,
        options: const ['fixed', 'filter'],
        optionLabels: const {'fixed': 'By name', 'filter': 'By what they say about themselves'},
      ),
      'disk-list': (f) => f.copyWith(label: 'Drives', help: 'Like sda'),
      for (final k in _filters) k: (f) => f.copyWith(multiline: true, help: _keyValue),
      'target-filter': (f) => f.copyWith(
        label: 'Which machines',
        multiline: true,
        help: 'One per line, a path in what the machine reports and a pattern, like /dmi/system/serial=ABC*',
      ),
      'template-counters': (f) => f.copyWith(multiline: true, help: 'One per line, like installation-nr=1'),
    },
    pickers: {
      'authorized-tokens': (s) async => [
        for (final t in jList(await s.client.get('/auto-install/tokens')))
          Choice(t.str('id'), detail: t.str('comment')),
      ],
      'id': (_) async => const [],
    },
  ),
  preset: const {
    'use-dhcp-network': true,
    'keyboard': 'en-us',
    'reboot-mode': 'reboot',
    'filesystem': 'filesystem=ext4',
    'disk-mode': 'fixed',
    'reboot-on-error': false,
    'netif-name-pinning-enabled': true,
  },
  createLabel: 'Add answer',
  prepare: _answer,
  editInitial: (j) => {
    ...j.raw,
    for (final k in [..._filters, 'template-counters'])
      if (j.has(k)) k: _lines(j[k]),
  },
  created: (a) => J.of(a).str('token').isEmpty ? null : J.of(a).str('token'),
  deleteText: (_) => 'Machines that would have got it get another one, or none. What is installed stays',
  empty: 'No answers yet',
);

String? _secret(Object? a) => J.of(a).str('secret', J.of(a).str('value', a is String ? a : '')).trim();

/// The secret, and what makes an installer image that signs in with it.
String? _imageCommand(Object? a) {
  final secret = _secret(a) ?? '', j = J.of(a);
  if (secret.isEmpty) return null;
  final id = j.str('id', j.obj('token').str('id', 'TOKEN-NAME'));
  final whole = secret.contains(':') ? secret : '$id:$secret';
  return '$whole\n\n'
      'To make an image with it, run this on a Proxmox host, with this manager’s address and your file. A certificate '
      'of the manager’s own needs --cert-fingerprint too:\n\n'
      'proxmox-auto-install-assistant prepare-iso --fetch-from http '
      '--url https://MANAGER:8443/api2/json/auto-install/answer '
      "--answer-auth-token '$whole' INPUT.iso";
}

final installTokens = Area(
  'Installer tokens',
  Ic.key,
  '/auto-install/tokens',
  subtitle: 'What an installer image signs in with',
  item: '/auto-install/tokens/{id}',
  reads: false,
  line: (j) => dots([
    j.str('created-by'),
    if (j.integer('expire-at') > 0) 'ends ${when(j, 'expire-at')}',
    first(j.str('comment')),
  ]),
  state: (j) => onOff(j, enable: 'enabled'),
  create: FormPlan(
    note:
        'Then prepare an image on a Proxmox host with: proxmox-auto-install-assistant prepare-iso --fetch-from http --url, '
        'this manager’s address and the token',
    tweaks: {'expire-at': (f) => f.copyWith(help: 'Seconds since 1970, or 0 for never')},
    pickers: {'id': (_) async => const []},
  ),
  createLabel: 'Add token',
  created: _imageCommand,
  steps: [
    AreaStep(
      'New secret',
      Ic.refreshCw,
      'PUT',
      '/auto-install/tokens/{id}',
      values: (_) => const {'regenerate-secret': true},
      confirm: (_) => 'Images made with the old one get no answer any more',
      destructive: true,
      answer: _imageCommand,
    ),
  ],
  empty: 'No tokens yet',
  deleteText: (_) => 'Images made with it get no answer any more',
);

/// Running tasks that move a guest from one place to another.
final migrations = Area(
  'Guests on the move',
  Ic.arrowRightLeft,
  '/remotes/tasks/migrations',
  idKey: 'upid',
  name: (j) => '${j.str('guest-type') == 'lxc' ? 'Container' : 'VM'} ${j.integer('vmid')}',
  line: (j) =>
      'From ${dots([j.str('remote'), j.str('node')])} to ${dots([j.str('target-remote', j.str('remote')), j.str('target-node')])}',
  empty: 'None right now',
);
