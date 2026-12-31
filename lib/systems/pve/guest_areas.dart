import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/host_pages.dart';
import '../proxmox/shared_areas.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'agent_screen.dart';
import 'datacenter_areas.dart' show permissionSteps;
import 'models.dart';
import 'node_areas.dart' show replicationState;

/// Everything about one guest beside its settings, snapshots and backups.
List<(String, List<Entry>)> guestGroups(Guest g) {
  final base = '/nodes/{node}/${g.kind}/{vmid}';
  return [
    (
      'This guest',
      [
        PageEntry(
          'Notes',
          Ic.notebookPen,
          (s, p) => NotesScreen(system: s, path: '${g.path}/config'),
          reads: '$base/config',
        ),
        PageEntry(
          'Tasks',
          Ic.listChecks,
          (s, p) => TaskListScreen(system: s, path: '/nodes/${g.node}/tasks', query: {'vmid': g.vmid}),
          reads: '/nodes/{node}/tasks',
        ),
        if (g.isVm) ...[
          PageEntry(
            'Guest agent',
            Ic.bot,
            (s, p) => AgentScreen(system: s, guest: g),
            subtitle: 'Addresses, disks, users, files and commands inside the VM',
            when: (a, p) => g.running,
          ),
          PageEntry(
            'Cloud-init files',
            Ic.cloud,
            (s, p) => CloudFilesScreen(system: s, guest: g),
            reads: '$base/cloudinit/dump',
          ),
          PageEntry(
            'QEMU monitor',
            Ic.squareTerminal,
            (s, p) => MonitorScreen(system: s, guest: g),
            when: (a, p) => g.running && a.can('POST', '$base/monitor', p),
          ),
        ],
      ],
    ),
    (
      'Availability',
      [
        PageEntry(
          'High availability',
          Ic.heartPulse,
          (s, p) => GuestHaScreen(system: s, guest: g),
          reads: '/cluster/ha/resources',
        ),
        Area(
          'Replication',
          Ic.copy,
          '/nodes/{node}/replication',
          item: '/cluster/replication/{id}',
          query: {'guest': g.vmid},
          subtitle: 'Copies of its disks on another node',
          reads: false,
          name: (j) => 'To ${j.str('target')}',
          line: (j) => dots([
            j.str('schedule', '*/15'),
            if (j.integer('last_sync') > 0) 'last ${when(j, 'last_sync')}',
            if (j.integer('duration') > 0) '${j.number('duration').toStringAsFixed(1)} s',
          ]),
          state: replicationState,
          createPath: '/cluster/replication',
          createLabel: 'Add job',
          preset: {'type': 'local', 'schedule': '*/15', 'id': '${g.vmid}-0'},
          create: const FormPlan(
            note: 'It needs another node and disks on ZFS. The ID is the guest and a number that isn’t taken',
            groups: [
              FormGroup('Job', ['id', 'target', 'schedule', 'rate', 'comment', 'disable']),
            ],
            hidden: {'type', 'remove_job', 'source'},
          ),
          empty: 'Not replicated',
          deletePlan: const FormPlan(),
          deleteText: (_) => 'The copy on the other node is deleted too, unless you keep it',
          steps: replicationSteps,
          children: replicationChildren,
        ),
      ],
    ),
    (
      'Firewall',
      [
        firewallRules('$base/firewall/rules'),
        Area(
          'Firewall options',
          Ic.settings2,
          '$base/firewall/options',
          single: true,
          note: 'They count once the firewall of the datacenter is on, for the network cards that have theirs on',
        ),
        firewallAliases('$base/firewall'),
        firewallSets('$base/firewall'),
        PageEntry(
          'Firewall log',
          Ic.scrollText,
          (s, p) => ServerTextScreen(
            system: s,
            path: '${g.path}/firewall/log',
            query: const {'limit': 1000},
            title: 'Firewall log',
          ),
          reads: '$base/firewall/log',
        ),
      ],
    ),
    (
      'Access',
      [
        Area(
          'Permissions',
          Ic.lock,
          '/access/acl',
          keep: (j, _) => j.str('path') == '/vms/${g.vmid}',
          name: (j) => j.str('ugid'),
          line: (j) => dots([j.str('roleid'), j.str('type')]),
          reads: false,
          edits: false,
          deletes: false,
          empty: 'No permissions of its own. Those of its pool and of the datacenter count too',
          tools: [
            for (final (kind, label) in const [('users', 'user'), ('groups', 'group'), ('tokens', 'token')])
              AreaStep(
                'Allow a $label',
                Ic.plus,
                'PUT',
                '/access/acl',
                plan: FormPlan(
                  groups: [
                    FormGroup('Permission', [kind, 'roles']),
                  ],
                  rest: false,
                ),
                values: (_) => {'path': '/vms/${g.vmid}'},
                submit: 'Allow',
              ),
          ],
          steps: permissionSteps,
        ),
      ],
    ),
    (
      'Everything else',
      [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s, place: p, below: base))],
    ),
  ];
}

final replicationSteps = <AreaStep>[
  AreaStep('Run now', Ic.play, 'POST', '/nodes/{node}/replication/{id}/schedule_now', done: 'It runs within a minute'),
];

final replicationChildren = <Entry>[
  PageEntry(
    'Log',
    Ic.scrollText,
    (s, p) => ServerTextScreen(
      system: s,
      path: '/nodes/${p['node']}/replication/${Uri.encodeComponent(p['id'] ?? '')}/log',
      title: 'Replication log',
    ),
  ),
];

/// The snapshots of a guest as the tree they are.
class SnapshotsView extends ConsumerWidget {
  const SnapshotsView({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '${guest.path}/snapshot';
    final tpl = '${guest.base}/snapshot';
    final place = guest.place;
    final value = watchGet(ref, system, path);
    final access = watchAccess(ref, system);
    final able = guest.remote == null
        ? watchGet(ref, system, '${guest.path}/feature', const {'feature': 'snapshot'}).value
        : null;
    final can = able == null || flag(J.of(able), 'hasFeature');
    return SystemBody(
      system: system,
      value: value,
      onRetry: () => refreshGet(ref, system, path),
      builder: (context, data) {
        final all = jList(data);
        final rows = <(int, J)>[];
        void walk(String parent, int depth) {
          final here = [
            for (final s in all)
              if (s.str('parent') == parent) s,
          ]..sort((a, b) => a.integer('snaptime', 1 << 40) - b.integer('snaptime', 1 << 40));
          for (final s in here) {
            if (rows.any((r) => r.$2.str('name') == s.str('name'))) continue;
            rows.add((depth, s));
            walk(s.str('name'), depth + 1);
          }
        }

        walk('', 0);
        // One whose parent is gone still shows.
        for (final s in all) {
          if (!rows.any((r) => r.$2.str('name') == s.str('name'))) rows.add((0, s));
        }
        final p = context.palette;
        return RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path),
          child: ListView(
            padding: pagePadding,
            children: [
              if (!can)
                const InlineNotice(
                  'The storage or a device of this guest doesn’t allow snapshots',
                  tone: NoticeTone.info,
                  margin: EdgeInsets.only(bottom: Space.x3),
                )
              else if (access.can('POST', tpl, place))
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x3),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      icon: const Icon(Ic.camera, size: 16),
                      label: const Text('Take snapshot'),
                      onPressed: () => takeSnapshot(context, system, guest),
                    ),
                  ),
                ),
              if (rows.length <= 1)
                const EmptyState(
                  icon: Ic.camera,
                  title: 'No snapshots',
                  message:
                      'A snapshot keeps the disks as they are now, to go back to. It is no backup: it stays on the same storage',
                ),
              if (rows.length > 1)
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, (depth, s)) in rows.indexed) ...[
                        if (i > 0) const Divider(indent: Space.x4),
                        ListTile(
                          contentPadding: EdgeInsets.only(left: Space.x4 + depth.clamp(0, 6) * 14.0, right: Space.x3),
                          leading: Icon(
                            s.str('name') == 'current' ? Ic.mapPin : Ic.camera,
                            size: 18,
                            color: s.str('name') == 'current' ? p.textPrimary : p.textSecondary,
                          ),
                          minLeadingWidth: 18,
                          title: Text(
                            s.str('name') == 'current' ? 'Now' : s.str('name'),
                            style: context.text.bodyMedium!.copyWith(
                              fontWeight: s.str('name') == 'current' ? FontWeight.w600 : null,
                            ),
                          ),
                          subtitle: s.str('name') == 'current'
                              ? null
                              : Text(
                                  dots([
                                    when(s, 'snaptime'),
                                    if (flag(s, 'vmstate')) 'with memory',
                                    first(s.str('description')),
                                  ]),
                                  maxLines: 2,
                                  style: context.text.bodySmall,
                                ),
                          trailing: s.str('name') == 'current'
                              ? null
                              : Icon(Ic.chevronRight, size: 18, color: p.textMuted),
                          onTap: s.str('name') == 'current'
                              ? null
                              : () => openPage<void>(
                                  context,
                                  SnapshotScreen(system: system, guest: guest, name: s.str('name')),
                                ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> takeSnapshot(BuildContext context, String system, Guest guest) => openPage<bool>(
  context,
  CallFormScreen(
    system: system,
    verb: 'POST',
    path: '${guest.base}/snapshot',
    place: guest.place,
    title: 'Snapshot of ${guest.name}',
    submit: 'Take snapshot',
    preset: {if (guest.isVm && guest.running) 'vmstate': true},
    plan: FormPlan(
      note: guest.isVm && guest.running
          ? 'With memory, going back puts the VM exactly where it is now. Without it, going back is like after a power cut'
          : null,
      groups: [
        FormGroup('Snapshot', ['snapname', if (guest.isVm && guest.running) 'vmstate', 'description']),
      ],
      hidden: {if (!guest.running) 'vmstate'},
      tweaks: {'vmstate': (f) => f.copyWith(label: 'Keep the memory too')},
    ),
  ),
);

/// One snapshot: what was set then, going back to it, and removing it.
class SnapshotScreen extends ConsumerWidget {
  const SnapshotScreen({super.key, required this.system, required this.guest, required this.name});

  final String system;
  final Guest guest;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final place = {...guest.place, 'snapname': name};
    final tpl = '${guest.base}/snapshot/{snapname}';
    final far = guest.remote != null;
    final path = far ? '${guest.path}/config' : fillPath('$tpl/config', place);
    final query = far ? {'state': 'active', 'snapshot': name} : const <String, Object?>{};
    final value = watchGet(ref, system, path, query);
    final access = watchAccess(ref, system);
    final steps = [
      AreaStep(
        'Go back to it',
        Ic.history,
        'POST',
        '$tpl/rollback',
        plan: const FormPlan(),
        submit: 'Go back',
        confirm: (_) =>
            'Everything that changed on the disks and in the settings of ${guest.name} since this snapshot is lost for good. '
            'Take a backup first to keep it',
        destructive: true,
        typed: true,
      ),
      AreaStep(
        'Edit the description',
        Ic.pencil,
        'PUT',
        '$tpl/config',
        plan: const FormPlan(),
        preset: (j) => {'description': j.str('description')},
        submit: 'Save',
      ),
      AreaStep(
        'Remove',
        Ic.trash2,
        'DELETE',
        tpl,
        confirm: (_) => 'You can’t go back to $name any more. ${guest.name} itself stays as it is now',
        destructive: true,
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, data) => ListView(
          padding: pagePadding,
          children: [
            StepBar(
              system: system,
              steps: [
                for (final s in steps)
                  if (access.can(s.verb, s.path, place)) s,
              ],
              place: place,
              item: J.of(data),
              name: name,
            ),
            const PageHeader('Settings at that time'),
            ValuesPanel(
              J.of(data),
              methods: [access.schema?.method('PUT', '${guest.base}/config')],
              shown: {'snaptime': (_, j) => when(j, 'snaptime')},
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether high availability looks after a guest, and how.
class GuestHaScreen extends ConsumerWidget {
  const GuestHaScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sid = '${guest.isVm ? 'vm' : 'ct'}:${guest.vmid}';
    final value = watchGet(ref, system, '/cluster/ha/resources');
    final access = watchAccess(ref, system);
    return Scaffold(
      appBar: AppBar(title: const Text('High availability')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/cluster/ha/resources'),
        builder: (context, data) {
          final j = jList(data).where((j) => j.str('sid') == sid).firstOrNull;
          final now = jList(
            watchGet(ref, system, '/cluster/ha/status/current').value,
          ).where((s) => s.str('sid') == sid).firstOrNull;
          if (j == null) {
            return EmptyState(
              icon: Ic.heartPulse,
              title: 'Not looked after',
              message:
                  'High availability starts a guest on another node when its own fails. It needs three votes and disks that '
                  'every node can reach',
              action: !access.can('POST', '/cluster/ha/resources')
                  ? null
                  : FilledButton(
                      onPressed: () => openPage<bool>(
                        context,
                        CallFormScreen(
                          system: system,
                          verb: 'POST',
                          path: '/cluster/ha/resources',
                          title: 'High availability',
                          fixed: {'sid': sid},
                          submit: 'Add',
                          confirm: (v) => v['state'] == 'stopped' || v['state'] == 'disabled'
                              ? '${guest.name} is shut down right away with this state'
                              : 'From now on the cluster starts, stops and moves ${guest.name}',
                        ),
                      ),
                      child: const Text('Look after it'),
                    ),
            );
          }
          return ListView(
            padding: pagePadding,
            children: [
              if (now != null) ...[
                StatusLabel(
                  '',
                  text: now.str('status'),
                  tone: now.str('state') == 'error' ? Tone.danger : Tone.success,
                ),
                const SizedBox(height: Space.x3),
              ],
              StepBar(
                system: system,
                place: {'sid': sid},
                item: j,
                name: '',
                steps: [
                  if (access.can('PUT', '/cluster/ha/resources/{sid}', {'sid': sid}))
                    AreaStep.open(
                      'Edit',
                      Ic.pencil,
                      (s, p, j) => CallFormScreen(
                        system: s,
                        verb: 'PUT',
                        path: '/cluster/ha/resources/{sid}',
                        place: p,
                        title: 'High availability',
                        initial: j.raw,
                        confirm: (v) => v['state'] == 'stopped' || v['state'] == 'disabled'
                            ? '${guest.name} is shut down right away with this state'
                            : 'The cluster follows the new settings at once',
                      ),
                    ),
                  if (access.can('DELETE', '/cluster/ha/resources/{sid}', {'sid': sid}))
                    AreaStep(
                      'Stop looking after it',
                      Ic.trash2,
                      'DELETE',
                      '/cluster/ha/resources/{sid}',
                      confirm: (_) => '${guest.name} keeps running, and stays down if its node fails',
                      destructive: true,
                    ),
                ],
              ),
              const SizedBox(height: Space.x4),
              ValuesPanel(j, methods: [access.schema?.method('PUT', '/cluster/ha/resources/{sid}')]),
            ],
          );
        },
      ),
    );
  }
}

/// What the generated cloud-init drive holds, and making it again.
class CloudFilesScreen extends ConsumerWidget {
  const CloudFilesScreen({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final waiting = [
      for (final j in jList(watchGet(ref, system, '${guest.path}/cloudinit').value))
        if (j.has('pending') || j.has('delete')) j.str('key'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Cloud-init files')),
      body: ListView(
        padding: pagePadding,
        children: [
          if (waiting.isNotEmpty)
            InlineNotice(
              'Not on the drive yet: ${waiting.join(', ')}',
              tone: NoticeTone.info,
              margin: const EdgeInsets.only(bottom: Space.x3),
            ),
          if (access.can('PUT', '/nodes/{node}/qemu/{vmid}/cloudinit', {'node': guest.node, 'vmid': '${guest.vmid}'}))
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Ic.refreshCw, size: 16),
                label: const Text('Write the drive again'),
                onPressed: () => runCall(
                  context,
                  system: system,
                  verb: 'PUT',
                  path: '${guest.path}/cloudinit',
                  label: 'Write the cloud-init drive',
                  confirm: 'The VM sees the new settings at its next start',
                ),
              ),
            ),
          for (final t in const ['user', 'network', 'meta']) ...[
            PageHeader('${Fmt.state(t)} data'),
            _Dump(system: system, path: '${guest.path}/cloudinit/dump', type: t),
          ],
        ],
      ),
    );
  }
}

class _Dump extends ConsumerWidget {
  const _Dump({required this.system, required this.path, required this.type});
  final String system;
  final String path;
  final String type;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = watchGet(ref, system, path, {'type': type});
    return Panel(
      child: v.hasError && !v.hasValue
          ? Text(describeError(v.error!).$2, style: context.text.bodySmall)
          : SelectableText('${v.value ?? ''}'.trimRight(), style: monoStyle(context, size: 11.5)),
    );
  }
}
