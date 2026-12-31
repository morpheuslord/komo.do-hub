import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../forms/system_form.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'models.dart';

/// What the nodes of a cluster wrote about who did what.
class ClusterLogScreen extends ConsumerStatefulWidget {
  const ClusterLogScreen({super.key, required this.system});
  final String system;

  @override
  ConsumerState<ClusterLogScreen> createState() => _ClusterLogScreenState();
}

class _ClusterLogScreenState extends ConsumerState<ClusterLogScreen> {
  String _filter = '';
  static const _query = {'max': 500};

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, '/cluster/log', _query);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Cluster log')),
      body: Column(
        children: [
          ListFilterField(hint: 'Search the log', onChanged: (v) => setState(() => _filter = v.toLowerCase().trim())),
          Expanded(
            child: SystemBody(
              system: widget.system,
              value: value,
              onRetry: () => refreshGet(ref, widget.system, '/cluster/log', _query),
              builder: (context, data) {
                final rows = [
                  for (final j in jList(data))
                    if ('${j.str('msg')} ${j.str('user')} ${j.str('node')} ${j.str('tag')}'.toLowerCase().contains(
                      _filter,
                    ))
                      j,
                ];
                if (rows.isEmpty) return const EmptyState(icon: Ic.scrollText, title: 'Nothing in the log');
                return SelectionArea(
                  child: ListView.separated(
                    padding: pagePadding,
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: Space.x4),
                    itemBuilder: (context, i) {
                      final j = rows[i];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            j.str('msg'),
                            style: monoStyle(
                              context,
                              size: 12,
                              color: j.integer('pri', 6) <= 3 ? p.tones.danger : null,
                            ),
                          ),
                          Text(
                            dots([when(j, 'time'), j.str('node'), j.str('tag'), j.str('user')]),
                            style: context.text.labelSmall!.copyWith(color: p.textMuted),
                          ),
                        ],
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Runs a backup job now. Proxmox has no call for that: its own interface
/// starts the same backup on each node, and so does this.
class RunBackupJobScreen extends ConsumerStatefulWidget {
  const RunBackupJobScreen({super.key, required this.system, required this.job});
  final String system;
  final J job;

  @override
  ConsumerState<RunBackupJobScreen> createState() => _RunBackupJobScreenState();
}

class _RunBackupJobScreenState extends ConsumerState<RunBackupJobScreen> {
  bool _busy = false;

  static const _own = {
    'enabled',
    'starttime',
    'dow',
    'id',
    'schedule',
    'type',
    'node',
    'comment',
    'next-run',
    'repeat-missed',
    'digest', //
  };

  Map<String, Object?> get _values {
    final model = <String, Object?>{};
    for (final e in widget.job.raw.entries) {
      if (_own.contains(e.key) || e.value == null) continue;
      model[e.key] = e.value is Map
          ? [
              for (final p in (e.value as Map).entries)
                '${p.key}=${p.value is bool ? (p.value == true ? 1 : 0) : p.value}',
            ].join(',')
          : e.value;
    }
    return model;
  }

  Future<void> _run(List<String> nodes) async {
    setState(() => _busy = true);
    // Side by side, as the nodes would do it on schedule.
    await Future.wait([
      for (final n in nodes)
        runCall(
          context,
          system: widget.system,
          verb: 'POST',
          path: '/nodes/$n/vzdump',
          values: _values,
          label: 'Back up on $n',
          done: 'Backup on $n finished',
        ),
    ]);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, '/cluster/resources');
    final only = widget.job.str('node');
    final all = value.hasValue ? ClusterResources(value.value).nodes : const <NodeRow>[];
    final online = [
      for (final n in all)
        if (n.online && (only.isEmpty || n.name == only)) n.name,
    ];
    final offline = [
      for (final n in all)
        if (!n.online && (only.isEmpty || n.name == only)) n.name,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Run backup job now')),
      body: SystemBody(
        system: widget.system,
        value: value,
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            FactsPanel([
              ('Storage', widget.job.str('storage', 'local')),
              ('Runs on', online.join(', ')),
              ('Left out, offline', offline.join(', ')),
            ]),
          ],
        ),
      ),
      bottomNavigationBar: EditorBar(
        dirty: false,
        busy: _busy,
        status: _busy ? 'Backups are running. You can leave this page' : 'Each node backs up its own guests',
        primaryLabel: 'Back up now',
        onPrimary: online.isEmpty ? null : () => _run(online),
      ),
    );
  }
}

/// Which guests and disks a backup job holds, and why some are left out.
class IncludedVolumesScreen extends ConsumerWidget {
  const IncludedVolumesScreen({super.key, required this.system, required this.id});
  final String system;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/cluster/backup/${Uri.encodeComponent(id)}/included_volumes';
    return Scaffold(
      appBar: AppBar(title: const Text('Guests and disks')),
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, path),
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final guests = J.of(data).objs('children');
          if (guests.isEmpty) return const EmptyState(icon: Ic.listTree, title: 'No guests in this job');
          return ListView.separated(
            padding: pagePadding,
            itemCount: guests.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
            itemBuilder: (context, i) {
              final g = guests[i];
              return Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${g.str('id')} ${g.str('name')}', style: context.text.titleSmall),
                    for (final v in g.objs('children'))
                      Padding(
                        padding: const EdgeInsets.only(top: Space.x2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            StatusLabel(
                              '',
                              text: '${v.str('id')}: ${flag(v, 'included') ? 'backed up' : 'left out'}',
                              tone: flag(v, 'included') ? Tone.success : Tone.warning,
                              dense: true,
                            ),
                            Text(
                              dots([v.str('name'), v.str('reason')]),
                              style: context.text.labelSmall!.copyWith(color: context.palette.textMuted),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// A pool: its guests and storages, with adding and removing them.
class PoolScreen extends ConsumerWidget {
  const PoolScreen({super.key, required this.system, required this.pool});
  final String system;
  final String pool;

  Map<String, Object?> get _query => {'poolid': pool};

  Future<void> _add(BuildContext context, WidgetRef ref, String kind) async {
    final client = await ref.read(systemClientProvider(system).future);
    final scope = PickScope(client: client, place: const {}, values: const {});
    final rows = jList(
      await scope.client.get(
        kind == 'vms' ? '/cluster/resources' : '/storage',
        query: kind == 'vms' ? {'type': 'vm'} : {},
      ),
    );
    if (!context.mounted) return;
    final picked = await pickChoices(
      context,
      title: kind == 'vms' ? 'Guests to add' : 'Storages to add',
      many: true,
      choices: [
        for (final j in rows)
          if (kind == 'vms')
            Choice(
              j.str('vmid'),
              label: '${j.str('vmid')} ${j.str('name')}',
              detail: j.str('pool').isEmpty ? j.str('node') : 'Now in ${j.str('pool')}',
            )
          else
            Choice(j.str('storage'), detail: j.str('type')),
      ],
    );
    if (picked == null || picked.isEmpty || !context.mounted) return;
    await runCall(
      context,
      system: system,
      verb: 'PUT',
      path: '/pools',
      label: 'Add to $pool',
      done: 'Added to $pool',
      values: {'poolid': pool, kind: picked.join(','), if (kind == 'vms') 'allow-move': true},
    );
  }

  /// `vnet/zone/name`, with a VLAN tag at the end where the pool has only one.
  static String _net(J m) => m.str('network', m.str('id').replaceFirst(RegExp('^network/'), ''));

  Future<void> _addNet(BuildContext context) => openPage<bool>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Add a VNet',
      fields: const [
        FieldSpec('vnet', label: 'VNet', format: 'pve-sdn-vnet-id', optional: false),
        FieldSpec('tag', label: 'VLAN tag', help: 'Empty for untagged only, * for every tag'),
      ],
      onSubmit: (context, v) async {
        final client = await ProviderScope.containerOf(
          context,
          listen: false,
        ).read(systemClientProvider(system).future);
        final vnets = jList(await client.get('/cluster/sdn/vnets'));
        final zone = vnets.where((n) => n.str('vnet') == '${v['vnet']}').firstOrNull?.str('zone') ?? '';
        if (!context.mounted) return false;
        if (zone.isEmpty) {
          showMessage(context, 'There is no VNet with this name');
          return false;
        }
        final tag = '${v['tag'] ?? ''}'.trim();
        return runCall(
          context,
          system: system,
          verb: 'PUT',
          path: '/pools',
          label: 'Add to $pool',
          done: 'Added to $pool',
          values: {'poolid': pool, 'network': 'vnet/$zone/${v['vnet']}${tag.isEmpty ? '' : '/$tag'}'},
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final value = watchGet(ref, system, '/pools', _query);
    final canEdit = access.may('Pool.Allocate', '/pool/$pool');
    return Scaffold(
      appBar: AppBar(
        title: Text(pool),
        actions: [
          if (canEdit) ...[
            IconButton(
              tooltip: 'Edit comment',
              icon: const Icon(Ic.pencil, size: 20),
              onPressed: () async {
                final text = await editFieldPage(
                  context,
                  spec: const FieldSpec('comment', multiline: true),
                  name: 'comment',
                  value: J.of(jList(value.value).firstOrNull?.raw ?? const <String, dynamic>{}).str('comment'),
                  system: system,
                );
                if (text == null || !context.mounted) return;
                await runCall(
                  context,
                  system: system,
                  verb: 'PUT',
                  path: '/pools',
                  label: 'Change comment',
                  done: 'Saved',
                  values: {'poolid': pool, 'comment': text},
                );
              },
            ),
            IconButton(
              tooltip: 'Remove pool',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await runCall(
                  context,
                  system: system,
                  verb: 'DELETE',
                  path: '/pools',
                  values: _query,
                  label: 'Remove $pool',
                  confirm: 'Only an empty pool can be removed. Permissions on it are removed too',
                  confirmLabel: 'Remove',
                  destructive: true,
                  done: 'Removed $pool',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/pools', _query),
        builder: (context, data) {
          final j = jList(data).firstOrNull ?? J.of(data);
          final members = j.objs('members');
          return ListView(
            padding: pagePadding,
            children: [
              if (j.str('comment').isNotEmpty) Text(j.str('comment'), style: context.text.bodyMedium),
              PageHeader('Members', trailing: Text('${members.length}', style: monoStyle(context, size: 12))),
              if (members.isEmpty) const EmptyState(icon: Ic.boxes, title: 'The pool is empty'),
              for (final m in members)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x2),
                  child: Panel(
                    padding: const EdgeInsets.only(left: Space.x4, top: Space.x2, bottom: Space.x2),
                    child: Row(
                      children: [
                        Icon(switch (m.str('type')) {
                          'storage' => Ic.hardDrive,
                          'network' || 'vnet' => Ic.network,
                          _ => Ic.monitor,
                        }, size: 18),
                        const SizedBox(width: Space.x3),
                        Expanded(
                          child: Text(switch (m.str('type')) {
                            'storage' => m.str('storage'),
                            'network' || 'vnet' => _net(m),
                            _ => '${m.str('vmid')} ${m.str('name')}',
                          }, style: context.text.bodyMedium),
                        ),
                        if (canEdit)
                          IconButton(
                            tooltip: 'Take out of the pool',
                            icon: const Icon(Ic.x, size: 16),
                            onPressed: () => runCall(
                              context,
                              system: system,
                              verb: 'PUT',
                              path: '/pools',
                              label: 'Take out of $pool',
                              done: 'Taken out of $pool',
                              confirm: 'It loses the permissions that come from the pool. Nothing else changes',
                              values: {
                                'poolid': pool,
                                switch (m.str('type')) {
                                  'storage' => 'storage',
                                  'network' || 'vnet' => 'network',
                                  _ => 'vms',
                                }: switch (m.str('type')) {
                                  'storage' => m.str('storage'),
                                  'network' || 'vnet' => _net(m),
                                  _ => m.str('vmid'),
                                },
                                'delete': 1,
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (canEdit)
                Wrap(
                  spacing: Space.x2,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _add(context, ref, 'vms'),
                      icon: const Icon(Ic.plus, size: 16),
                      label: const Text('Guests'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _add(context, ref, 'storage'),
                      icon: const Icon(Ic.plus, size: 16),
                      label: const Text('Storages'),
                    ),
                    if (access.schema?.method('PUT', '/pools')?.field('network') != null)
                      OutlinedButton.icon(
                        onPressed: () => _addNet(context),
                        icon: const Icon(Ic.plus, size: 16),
                        label: const Text('VNet'),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

/// What applying the network changes would write on each node.
class SdnDryRunScreen extends ConsumerWidget {
  const SdnDryRunScreen({super.key, required this.system});
  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nodes = watchGet(ref, system, '/nodes');
    return Scaffold(
      appBar: AppBar(title: const Text('Changes that wait')),
      body: SystemBody(
        system: system,
        value: nodes,
        builder: (context, data) => ListView(
          padding: pagePadding,
          children: [
            for (final n in jList(data)) ...[
              PageHeader(n.str('node')),
              Consumer(
                builder: (context, ref, _) {
                  final v = watchGet(ref, system, '/cluster/sdn/dry-run', {'node': n.str('node')});
                  if (v.hasError) return Text('${v.error}', style: context.text.bodySmall);
                  if (!v.hasValue) return const LinearProgressIndicator(minHeight: 2);
                  final j = J.of(v.value);
                  final text = [
                    j.str('interfaces-diff'),
                    j.str('frr-diff'),
                  ].where((t) => t.trim().isNotEmpty).join('\n');
                  return Panel(
                    child: SelectableText(
                      text.isEmpty ? 'Nothing changes here' : text,
                      style: monoStyle(context, size: 11.5),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The next times a schedule would run.
class ScheduleScreen extends ConsumerWidget {
  const ScheduleScreen({super.key, required this.system, required this.schedule});
  final String system;
  final String schedule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = {'schedule': schedule, 'iterations': 20};
    return Scaffold(
      appBar: AppBar(title: Text(schedule)),
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, '/cluster/jobs/schedule-analyze', query),
        builder: (context, data) => ListView(
          padding: pagePadding,
          children: [
            LinkPanel([
              for (final j in jList(data))
                LinkRow(Ic.clock, Fmt.dateTime(j.integer('timestamp') * 1000), null, trailing: j.str('utc')),
            ]),
          ],
        ),
      ),
    );
  }
}
