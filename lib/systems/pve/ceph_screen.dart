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
import '../areas/area.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';

/// The health of Ceph: warnings with muting, services, how full and how busy
/// it is.
class CephScreen extends ConsumerWidget {
  const CephScreen({super.key, required this.system});
  final String system;

  static (String, Tone) health(String s) => switch (s) {
    'HEALTH_OK' => ('Healthy', Tone.success),
    'HEALTH_WARN' => ('Has warnings', Tone.warning),
    'HEALTH_ERR' => ('Has errors', Tone.danger),
    _ => ('Unknown', Tone.idle),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final value = watchGet(ref, system, '/cluster/ceph/status');
    return Scaffold(
      appBar: AppBar(title: const Text('Ceph')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/cluster/ceph/status'),
        builder: (context, data) {
          final j = J.of(data), h = j.obj('health'), pg = j.obj('pgmap');
          final (words, tone) = health(h.str('status'));
          final osd = j.obj('osdmap').has('osdmap') ? j.obj('osdmap').obj('osdmap') : j.obj('osdmap');
          final total = pg.number('bytes_total'), used = pg.number('bytes_used');
          final muted = {for (final m in h.objs('mutes')) m.str('code')};
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, '/cluster/ceph/status'),
            child: ListView(
              padding: pagePadding,
              children: [
                StatusLabel('', text: words, tone: tone),
                for (final c in h.obj('checks').raw.entries)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.x2),
                    child: Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(J.of(c.value).obj('summary').str('message', c.key), style: context.text.titleSmall),
                          for (final d in J.of(c.value).objs('detail').take(10))
                            Text(d.str('message'), style: monoStyle(context, size: 11.5)),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  c.key,
                                  style: monoStyle(context, size: 11, color: context.palette.textMuted),
                                ),
                              ),
                              if (access.can('PUT', '/cluster/ceph/health-mute/{code}'))
                                TextButton(
                                  onPressed: () => muted.contains(c.key)
                                      ? runCall(
                                          context,
                                          system: system,
                                          verb: 'PUT',
                                          path: '/cluster/ceph/health-mute/${c.key}',
                                          values: const {'value': 0},
                                          label: 'Unmute ${c.key}',
                                        )
                                      : openPage<bool>(
                                          context,
                                          CallFormScreen(
                                            system: system,
                                            verb: 'PUT',
                                            path: '/cluster/ceph/health-mute/{code}',
                                            place: {'code': c.key},
                                            title: 'Mute ${c.key}',
                                            fixed: const {'value': 1},
                                            submit: 'Mute',
                                            plan: const FormPlan(
                                              note: 'A muted warning no longer counts, but stays in this list',
                                            ),
                                          ),
                                        ),
                                  child: Text(muted.contains(c.key) ? 'Unmute' : 'Mute'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                const PageHeader('Space'),
                Panel(
                  child: MetricBar(
                    label: 'Used',
                    metric: Metric.disk,
                    percent: total <= 0 ? 0 : used / total * 100,
                    detail: '${Fmt.bytes(used)} of ${Fmt.bytes(total)}',
                  ),
                ),
                const PageHeader('Now'),
                FactsPanel([
                  ('Read', '${Fmt.bytes(pg.number('read_bytes_sec'))}/s, ${pg.integer('read_op_per_sec')} per second'),
                  (
                    'Written',
                    '${Fmt.bytes(pg.number('write_bytes_sec'))}/s, ${pg.integer('write_op_per_sec')} per second',
                  ),
                  if (pg.number('recovering_bytes_per_sec') > 0)
                    ('Recovery', '${Fmt.bytes(pg.number('recovering_bytes_per_sec'))}/s'),
                ]),
                const PageHeader('Parts'),
                FactsPanel([
                  (
                    'OSDs',
                    '${osd.integer('num_osds')}, ${osd.integer('num_up_osds')} up, ${osd.integer('num_in_osds')} in',
                  ),
                  ('Monitors with a vote', j.strs('quorum_names').join(', ')),
                  ('Manager', j.obj('mgrmap').str('active_name')),
                  for (final s in pg.objs('pgs_by_state')) ('PGs ${s.str('state_name')}', s.str('count')),
                ]),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Every OSD by its host, with how full and how fast it is.
class OsdScreen extends ConsumerWidget {
  const OsdScreen({super.key, required this.system, required this.node});
  final String system;
  final String node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/nodes/$node/ceph/osd';
    final access = watchAccess(ref, system);
    return Scaffold(
      appBar: AppBar(title: const Text('OSDs')),
      floatingActionButton: access.schema != null && access.can('POST', '/nodes/{node}/ceph/osd', {'node': node})
          ? FloatingActionButton.extended(
              onPressed: () => openPage<bool>(
                context,
                CallFormScreen(
                  system: system,
                  verb: 'POST',
                  path: '/nodes/{node}/ceph/osd',
                  place: {'node': node},
                  title: 'Add OSD',
                  submit: 'Add OSD',
                  plan: const FormPlan(
                    groups: [
                      FormGroup('Drive', ['dev', 'encrypted', 'crush-device-class']),
                      FormGroup('Faster drives for its database', [
                        'db_dev',
                        'db_dev_size',
                        'wal_dev',
                        'wal_dev_size',
                      ], open: false),
                    ],
                  ),
                  destructive: true,
                  confirm: (v) => 'Everything on ${v['dev']} is lost for good',
                  typeToConfirm: 'wipe',
                ),
              ),
              icon: const Icon(Ic.plus, size: 18),
              label: const Text('Add OSD'),
              elevation: 0,
            )
          : null,
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, path),
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final hosts = <(String, List<J>)>[];
          void walk(J n) {
            final kids = n.objs('children');
            if (n.str('type') == 'host') {
              hosts.add((
                n.str('name'),
                [
                  for (final k in kids)
                    if (k.str('type') == 'osd') k,
                ],
              ));
            }
            kids.forEach(walk);
          }

          walk(J.of(data).obj('root'));
          if (hosts.isEmpty) return const EmptyState(icon: Ic.hardDrive, title: 'No OSDs yet');
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path),
            child: ListView(
              padding: pagePadding,
              children: [
                for (final (host, osds) in hosts) ...[
                  PageHeader(host),
                  for (final o in osds)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x2),
                      child: Panel(
                        onTap: () => openPage<void>(
                          context,
                          _area(host).itemPage(system, {'node': host, 'osdid': o.str('id')}, o),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(o.str('name'), style: context.text.titleSmall),
                            StatusLabel(
                              '',
                              text: dots([Fmt.state(o.str('status')), if (o.integer('in') == 1) 'in' else 'out']),
                              tone: o.str('status') == 'up'
                                  ? (o.integer('in') == 1 ? Tone.success : Tone.warning)
                                  : Tone.danger,
                              dense: true,
                            ),
                            const SizedBox(height: Space.x2),
                            MetricBar(
                              label: 'Used',
                              metric: Metric.disk,
                              percent: o.number('percent_used'),
                              detail: '${Fmt.bytes(o.number('bytes_used'))} of ${Fmt.bytes(o.number('total_space'))}',
                            ),
                            const SizedBox(height: Space.x1),
                            Text(
                              dots([
                                o.str('device_class'),
                                'answers in ${o.integer('commit_latency_ms')} ms',
                                '${o.integer('pgs')} PGs',
                                o.str('ceph_version_short'),
                              ]),
                              style: context.text.labelSmall!.copyWith(color: context.palette.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  static Area _area(String host) => Area(
    'OSD',
    Ic.hardDrive,
    '/nodes/{node}/ceph/osd',
    item: '/nodes/{node}/ceph/osd/{osdid}',
    idKey: 'id',
    reads: false,
    edits: false,
    name: (j) => j.str('name', 'osd.${j.str('id')}'),
    hidden: const {'children', 'leaf', 'host'},
    steps: [
      for (final (label, icon, verb, text) in [
        ('Start', Ic.play, 'start', null),
        ('Restart', Ic.rotateCw, 'restart', 'The OSD is away for a moment. Do one after the other'),
        ('Stop', Ic.square, 'stop', 'Its data is served from the other copies until you start it again'),
      ])
        AreaStep(
          label,
          icon,
          'POST',
          '/nodes/{node}/ceph/$verb',
          values: (j) => {'service': 'osd.${j.str('id')}'},
          confirm: text == null ? null : (_) => text,
        ),
      AreaStep(
        'Take in',
        Ic.logIn,
        'POST',
        '/nodes/{node}/ceph/osd/{osdid}/in',
        when: (j) => j.integer('in') != 1,
        confirm: (_) => 'Data moves back onto it',
      ),
      AreaStep(
        'Take out',
        Ic.logOut,
        'POST',
        '/nodes/{node}/ceph/osd/{osdid}/out',
        when: (j) => j.integer('in') == 1,
        confirm: (_) => 'Its data moves to the other OSDs, which takes a while and slows Ceph down',
      ),
      const AreaStep('Scrub', Ic.scanSearch, 'POST', '/nodes/{node}/ceph/osd/{osdid}/scrub', plan: FormPlan()),
    ],
    children: [
      safetyEntry('osd', (p) => p['osdid']!),
      const Area('Details', Ic.info, '/nodes/{node}/ceph/osd/{osdid}/metadata', single: true, edits: false),
      const Area(
        'Volumes',
        Ic.hardDrive,
        '/nodes/{node}/ceph/osd/{osdid}/lv-info',
        single: true,
        edits: false,
        subtitle: 'Where its data is on the drive',
      ),
    ],
    deletePlan: const FormPlan(),
    deleteText: (_) =>
        'The copy on this OSD is lost for good, with or without cleaning up. It has to be stopped and out',
    typedDelete: true,
  );
}

/// Asks Ceph whether a service can be stopped without losing anything.
PageEntry safetyEntry(String service, String Function(Place p) id) => PageEntry(
  'Is it safe to stop?',
  Ic.shieldCheck,
  (s, p) => _SafetyScreen(system: s, node: p['node']!, service: service, id: id(p)),
  reads: '/nodes/{node}/ceph/cmd-safety',
);

class _SafetyScreen extends ConsumerWidget {
  const _SafetyScreen({required this.system, required this.node, required this.service, required this.id});
  final String system;
  final String node;
  final String service;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/nodes/${Uri.encodeComponent(node)}/ceph/cmd-safety';
    Widget part(String action, String what) {
      final value = watchGet(ref, system, path, {'service': service, 'id': id, 'action': action});
      final j = J.of(value.value);
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(what, style: context.text.titleSmall),
            const SizedBox(height: Space.x2),
            if (value.hasError && !value.hasValue)
              Text(describeError(value.error!).$2, style: context.text.bodySmall)
            else if (!value.hasValue)
              const LinearProgressIndicator(minHeight: 2)
            else ...[
              StatusLabel(
                '',
                text: flag(j, 'safe') ? 'Ceph says yes' : 'Ceph says no',
                tone: flag(j, 'safe') ? Tone.success : Tone.danger,
              ),
              if (j.str('status').isNotEmpty) ...[
                const SizedBox(height: Space.x2),
                SelectableText(j.str('status'), style: context.text.bodySmall),
              ],
            ],
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('$service.$id')),
      body: ListView(
        padding: pagePadding,
        children: [
          part('stop', 'Stop it for a while'),
          const SizedBox(height: Space.x2),
          part('destroy', 'Remove it for good'),
        ],
      ),
    );
  }
}
