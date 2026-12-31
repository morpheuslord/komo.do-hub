import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../forms/system_form.dart';
import '../proxmox/archive_screen.dart';
import '../proxmox/host_pages.dart';
import '../proxmox/pickers.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import 'models.dart';

/// One backup of a guest on a storage.
class Backup {
  const Backup(this.j, this.storage, {this.pbs = false});
  final J j;
  final String storage;

  /// On a Proxmox Backup Server.
  final bool pbs;

  String get volid => j.str('volid');
  String get file => volid.split('/').last;
  int get vmid => j.integer('vmid');
  bool get isVm => j.str('subtype') == 'qemu' || volid.contains('vzdump-qemu') || volid.contains('backup/vm/');
  bool get locked => flag(j, 'protected');
  String get notes => first(j.str('notes'));
  String? get verified => j.obj('verification').strOrNull('state');

  String get line => dots([
    Fmt.bytes(j.number('size')),
    storage,
    j.str('format').replaceFirst('pbs-', ''),
    if (j.str('encrypted').isNotEmpty) 'encrypted',
    if (locked) 'protected',
  ]);

  String get path => '/storage/${Uri.encodeComponent(storage)}/content/${Uri.encodeComponent(volid)}';
}

/// The backups of one guest across every storage of its node.
class GuestBackups extends ConsumerWidget {
  const GuestBackups({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = '/nodes/${guest.node}/storage';
    const query = {'content': 'backup', 'enabled': 1};
    final storages = watchGet(ref, system, list, query);
    final access = watchAccess(ref, system);
    return SystemBody(
      system: system,
      value: storages,
      onRetry: () => refreshGet(ref, system, list, query),
      builder: (context, data) {
        final all = <Backup>[];
        final broken = <String>[];
        var loading = false;
        for (final s in jList(data)) {
          final name = s.str('storage');
          if (s.integer('active', 1) == 0) {
            broken.add(name);
            continue;
          }
          final v = watchGet(ref, system, '$list/${Uri.encodeComponent(name)}/content', {
            'content': 'backup',
            'vmid': guest.vmid,
          });
          if (v.hasValue) {
            all.addAll([for (final j in jList(v.value)) Backup(j, name, pbs: s.str('type') == 'pbs')]);
          } else if (v.hasError) {
            broken.add(name);
          } else {
            loading = true;
          }
        }
        all.sort((a, b) => b.j.integer('ctime') - a.j.integer('ctime'));
        return RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, list, query),
          child: ListView(
            padding: pagePadding,
            children: [
              if (jList(data).isEmpty)
                const EmptyState(
                  icon: Ic.archive,
                  title: 'No storage for backups',
                  message: 'Add a storage that may hold backups first',
                )
              else ...[
                if (access.can('POST', '/nodes/{node}/vzdump', {'node': guest.node}))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x3),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        icon: const Icon(Ic.archive, size: 16),
                        label: const Text('Back up now'),
                        onPressed: () => backUpNow(context, system, guest),
                      ),
                    ),
                  ),
                for (final b in broken)
                  InlineNotice('$b can’t be read right now', margin: const EdgeInsets.only(bottom: Space.x2)),
                if (loading) const LinearProgressIndicator(minHeight: 2),
                if (all.isEmpty && !loading && broken.isEmpty)
                  EmptyState(icon: Ic.archive, title: 'No backups of ${guest.name}'),
                for (final b in all)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: BackupTile(system: system, node: guest.node, backup: b, guest: guest),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class BackupTile extends StatelessWidget {
  const BackupTile({super.key, required this.system, required this.node, required this.backup, this.guest, this.title});

  final String system;
  final String node;
  final Backup backup;
  final Guest? guest;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, b = backup;
    return Panel(
      onTap: () => openPage<void>(context, BackupScreen(system: system, node: node, backup: b, guest: guest)),
      child: Row(
        children: [
          Icon(b.locked ? Ic.lock : Ic.archive, size: 18, color: p.textSecondary),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title ?? when(b.j, 'ctime'), style: context.text.bodyMedium),
                if (title != null) Text(when(b.j, 'ctime'), style: context.text.bodySmall),
                if (b.notes.isNotEmpty) Text(b.notes, maxLines: 1, style: context.text.bodySmall),
                Text(
                  b.line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelSmall!.copyWith(color: p.textMuted),
                ),
              ],
            ),
          ),
          if (b.verified != null)
            StatusLabel(
              '',
              dense: true,
              text: b.verified == 'ok' ? 'Verified' : 'Damaged',
              tone: b.verified == 'ok' ? Tone.success : Tone.danger,
            ),
          Icon(Ic.chevronRight, size: 18, color: p.textMuted),
        ],
      ),
    );
  }
}

Future<void> backUpNow(BuildContext context, String system, Guest guest) => openPage<bool>(
  context,
  CallFormScreen(
    system: system,
    verb: 'POST',
    path: '/nodes/{node}/vzdump',
    place: {'node': guest.node},
    title: 'Back up ${guest.name}',
    submit: 'Back up',
    fixed: {'vmid': '${guest.vmid}'},
    preset: const {'mode': 'snapshot', 'compress': 'zstd', 'remove': false, 'notes-template': '{{guestname}}'},
    plan: FormPlan(
      groups: const [
        FormGroup('Backup', ['storage', 'mode', 'compress', 'notes-template', 'protected', 'remove']),
        FormGroup('Notification', ['notification-mode', 'mailto', 'mailnotification'], open: false),
      ],
      hidden: const {
        'all',
        'exclude',
        'node',
        'pool',
        'stdout',
        'quiet',
        'job-id',
        'dumpdir',
        'maxfiles',
        'stop',
        'script',
      },
      tweaks: {
        'remove': (f) => f.copyWith(
          label: 'Prune older backups',
          help:
              'Deletes the older backups of this guest that the storage’s retention doesn’t keep. They are gone for good',
        ),
        'mode': (f) => f.copyWith(
          help: 'Snapshot keeps the guest running, suspend pauses it, stop shuts it down while the backup runs',
        ),
      },
      pickers: {'storage': pickStorage('backup')},
    ),
    confirm: null,
  ),
);

/// One backup: restore it, look into it, keep it or remove it.
class BackupScreen extends ConsumerWidget {
  const BackupScreen({super.key, required this.system, required this.node, required this.backup, this.guest});

  final String system;
  final String node;
  final Backup backup;

  /// The guest it was opened from, to restore over.
  final Guest? guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = backup, base = '/nodes/$node${b.path}';
    final place = {'node': node, 'storage': b.storage, 'volume': b.volid};
    const tpl = '/nodes/{node}/storage/{storage}/content/{volume}';
    final access = watchAccess(ref, system);
    final kind = b.isVm ? 'qemu' : 'lxc';
    final owner =
        guest ??
        ClusterResources(
          watchGet(ref, system, '/cluster/resources').value,
        ).guests.where((g) => g.vmid == b.vmid).firstOrNull;
    // Its notes and its lock can have changed since the list was read.
    final now = watchGet(ref, system, '/nodes/$node/storage/${Uri.encodeComponent(b.storage)}/content', {
      'content': 'backup',
      'vmid': b.vmid,
    }).value;
    final j = jList(now).where((x) => x.str('volid') == b.volid).firstOrNull ?? b.j;
    final gone = now != null && !jList(now).any((x) => x.str('volid') == b.volid);
    final locked = flag(j, 'protected');
    final canRestore = access.can('POST', '/nodes/{node}/$kind', place);
    return Scaffold(
      appBar: AppBar(title: Text(when(j, 'ctime'))),
      body: gone
          ? const EmptyState(icon: Ic.archive, title: 'This backup is gone')
          : ListView(
              padding: pagePadding,
              children: [
                StepBar(
                  system: system,
                  place: place,
                  item: j,
                  name: '',
                  steps: [
                    if (canRestore)
                      AreaStep.open(
                        'Restore as new',
                        Ic.copyPlus,
                        (s, p, _) => RestoreScreen(system: s, node: node, backup: b),
                        primary: true,
                      ),
                    if (canRestore && owner != null)
                      AreaStep.open(
                        'Restore over ${owner.name}',
                        Ic.history,
                        (s, p, _) => RestoreScreen(system: s, node: owner.node, backup: b, over: owner),
                      ),
                    if (b.pbs)
                      AreaStep.open('Take out files', Ic.folderOpen, (s, p, _) {
                        final base = '/nodes/$node/storage/${Uri.encodeComponent(b.storage)}/file-restore';
                        return ArchiveScreen(
                          system: s,
                          list: '$base/list',
                          download: '$base/download',
                          query: {'volume': b.volid},
                        );
                      }),
                    AreaStep.open(
                      'Show its settings',
                      Ic.fileText,
                      (s, p, _) => ServerTextScreen(
                        system: s,
                        path: '/nodes/$node/vzdump/extractconfig',
                        query: {'volume': b.volid},
                        title: 'Settings in the backup',
                      ),
                    ),
                    if (access.can('PUT', tpl, place)) ...[
                      AreaStep.open(
                        'Notes',
                        Ic.notebookPen,
                        (s, p, _) => NotesScreen(system: s, path: base, field: 'notes', clears: false),
                      ),
                      AreaStep(
                        locked ? 'Allow removing' : 'Protect',
                        locked ? Ic.lockOpen : Ic.lock,
                        'PUT',
                        tpl,
                        values: (_) => {'protected': locked ? 0 : 1},
                        done: locked ? 'No longer protected' : 'Protected from removing and pruning',
                      ),
                    ],
                    if (!locked && access.can('DELETE', tpl, place))
                      AreaStep(
                        'Remove',
                        Ic.trash2,
                        'DELETE',
                        tpl,
                        values: (_) => const {'delay': 5},
                        confirm: (_) =>
                            'The backup of ${b.isVm ? 'VM' : 'container'} ${b.vmid} from ${when(j, 'ctime')} is deleted for good',
                        destructive: true,
                      ),
                  ],
                ),
                const SizedBox(height: Space.x4),
                FactsPanel(
                  [
                    ('Guest', '${b.vmid}${owner == null ? '' : ' ${owner.name}'}'),
                    ('Kind', b.isVm ? 'Virtual machine' : 'Container'),
                    ('Made', when(j, 'ctime')),
                    ('Size', Fmt.bytes(j.number('size'))),
                    ('Storage', b.storage),
                    ('Format', j.str('format')),
                    ('Encrypted', j.str('encrypted').isEmpty ? '' : 'Yes'),
                    ('Protected', locked ? 'Yes, it can’t be removed or pruned' : 'No'),
                    if (b.verified != null)
                      ('Verified', b.verified == 'ok' ? 'Yes, everything reads back' : 'It failed: ${b.verified}'),
                    ('Notes', j.str('notes')),
                    ('File', b.volid),
                  ],
                  mono: const {'File'},
                ),
              ],
            ),
    );
  }
}

/// Brings a backup back, as a new guest or over the one it came from.
class RestoreScreen extends ConsumerWidget {
  const RestoreScreen({super.key, required this.system, required this.node, required this.backup, this.over});

  final String system;
  final String node;
  final Backup backup;
  final Guest? over;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = over != null ? null : ref.watch(freshIdProvider(system));
    if (over == null && !next!.hasValue && !next.hasError) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
      );
    }
    final b = backup, vm = b.isVm;
    final running = over?.running ?? false;
    if (running) {
      return Scaffold(
        appBar: AppBar(title: Text('Restore over ${over!.name}')),
        body: EmptyState(
          icon: Ic.power,
          title: '${over!.name} is running',
          message: 'Shut it down first. Restoring replaces its disks',
        ),
      );
    }
    return CallFormScreen(
      system: system,
      verb: 'POST',
      path: '/nodes/{node}/${vm ? 'qemu' : 'lxc'}',
      place: {'node': node},
      title: over == null ? 'Restore as new' : 'Restore over ${over!.name}',
      submit: 'Restore',
      fixed: {
        if (vm) 'archive': b.volid else ...{'ostemplate': b.volid, 'restore': 1},
        if (over != null) ...{'vmid': over!.vmid, 'force': 1},
      },
      preset: {
        if (over == null) ...{'vmid': next!.value ?? '', 'unique': true},
      },
      destructive: over != null,
      typeToConfirm: over?.name,
      confirm: over == null
          ? null
          : (_) =>
                'Every disk of ${over!.name} is deleted and replaced with the backup from ${when(b.j, 'ctime')}. What changed since '
                'then is lost for good${vm ? '' : ', its mount points included'}',
      plan: FormPlan(
        groups: [
          FormGroup('Restore', [
            if (over == null) 'vmid',
            'storage',
            if (over == null) 'unique',
            if (!vm) 'unprivileged',
            'start',
            if (vm && b.pbs) 'live-restore',
            'bwlimit',
            if (over != null) 'allow-identity-mismatch',
          ]),
          FormGroup('Change on the way', [
            if (vm) ...['name', 'memory', 'cores', 'sockets'] else ...['hostname', 'memory', 'cores'],
          ], open: false),
        ],
        rest: false,
        tweaks: {
          'allow-identity-mismatch': (f) => f.copyWith(
            label: 'Even if the backup is of another guest',
            help: 'The server stops when the backup was made of a different guest that had the same number',
          ),
          'unique': (f) => f.copyWith(label: 'New network addresses', help: 'So that it can run beside the original'),
          'live-restore': (f) => f.copyWith(
            help: 'It starts while the data still arrives. If that fails, what it wrote meanwhile is lost',
          ),
          'storage': (f) => f.copyWith(help: 'Empty for the storage it came from', optional: vm),
        },
        pickers: {'storage': pickStorage(vm ? 'images' : 'rootdir')},
      ),
    );
  }
}

/// The next free guest number of a cluster.
final freshIdProvider = FutureProvider.autoDispose.family<String, String>((ref, system) async {
  final client = await ref.watch(systemClientProvider(system).future);
  return '${await client.get('/cluster/nextid')}';
}, retry: (_, _) => null);

/// Which backups of a storage a retention would keep, before it deletes the
/// others.
class PruneScreen extends ConsumerStatefulWidget {
  const PruneScreen({super.key, required this.system, required this.node, required this.storage, this.vmid});

  final String system;
  final String node;
  final String storage;
  final int? vmid;

  @override
  ConsumerState<PruneScreen> createState() => _PruneScreenState();
}

class _PruneScreenState extends ConsumerState<PruneScreen> {
  static const _keeps = ['keep-last', 'keep-hourly', 'keep-daily', 'keep-weekly', 'keep-monthly', 'keep-yearly'];
  final _numbers = {for (final k in _keeps) k: TextEditingController()};
  int? _vmid;
  List<J>? _plan;
  bool _busy = false;
  bool _filled = false;

  @override
  void initState() {
    super.initState();
    _vmid = widget.vmid;
  }

  @override
  void dispose() {
    for (final c in _numbers.values) {
      c.dispose();
    }
    super.dispose();
  }

  String get _path => '/nodes/${widget.node}/storage/${Uri.encodeComponent(widget.storage)}/prunebackups';
  String get _rule => [
    for (final e in _numbers.entries)
      if (e.value.text.trim().isNotEmpty && e.value.text.trim() != '0') '${e.key}=${e.value.text.trim()}',
  ].join(',');

  Future<void> _preview() async {
    if (_rule.isEmpty) {
      showMessage(context, 'Say how many to keep. With nothing filled in, all are kept');
      return;
    }
    setState(() => _busy = true);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final got = jList(await client.get(_path, query: {'prune-backups': _rule, 'vmid': ?_vmid}));
      if (mounted) setState(() => _plan = got..sort((a, b) => b.integer('ctime') - a.integer('ctime')));
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = watchGet(ref, widget.system, '/storage/${Uri.encodeComponent(widget.storage)}');
    if (!_filled && config.hasValue) {
      _filled = true;
      for (final part in J.of(config.value).str('prune-backups').split(',')) {
        final i = part.indexOf('=');
        if (i > 0) _numbers[part.substring(0, i)]?.text = part.substring(i + 1);
      }
    }
    final plan = _plan, p = context.palette;
    final removed = plan?.where((j) => j.str('mark') == 'remove').toList() ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Prune backups')),
      body: ListView(
        padding: pagePadding,
        children: [
          Text(
            'Keeps the newest backup of each hour, day, week and so on, for each guest. Protected ones always stay',
            style: context.text.bodySmall!.copyWith(color: p.textSecondary),
          ),
          const SizedBox(height: Space.x3),
          for (final e in _numbers.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x2),
              child: Row(
                children: [
                  Expanded(child: Text(Fmt.state(e.key.replaceFirst('keep-', 'keep ')))),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: e.value,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.right,
                      onChanged: (_) => setState(() => _plan = null),
                      decoration: const InputDecoration(isDense: true),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              Expanded(child: Text(_vmid == null ? 'Every guest' : 'Only guest $_vmid')),
              TextButton(
                onPressed: () async {
                  final client = await ref.read(systemClientProvider(widget.system).future);
                  final rows = jList(
                    await client.get(
                      '/nodes/${widget.node}/storage/${Uri.encodeComponent(widget.storage)}/content',
                      query: {'content': 'backup'},
                    ),
                  );
                  final ids = {for (final r in rows) r.integer('vmid')}.toList()..sort();
                  if (!context.mounted) return;
                  final picked = await pickChoices(
                    context,
                    title: 'Which guest',
                    choices: [
                      const Choice('', label: 'Every guest'),
                      for (final i in ids) Choice('$i'),
                    ],
                  );
                  if (picked != null && mounted) {
                    setState(() {
                      _vmid = int.tryParse(picked.first);
                      _plan = null;
                    });
                  }
                },
                child: const Text('Change'),
              ),
            ],
          ),
          const SizedBox(height: Space.x3),
          OutlinedButton(onPressed: _busy ? null : _preview, child: const Text('Show what would go')),
          if (plan != null) ...[
            PageHeader('${removed.length} of ${plan.length} would be deleted'),
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (i, j) in plan.indexed) ...[
                    if (i > 0) const Divider(indent: Space.x4),
                    KeyValueRow(
                      '${j.str('vmid')}  ${when(j, 'ctime')}',
                      '',
                      valueWidget: StatusLabel(
                        '',
                        dense: true,
                        text: switch (j.str('mark')) {
                          'remove' => 'Delete',
                          'protected' => 'Protected',
                          'renamed' => 'Renamed, kept',
                          _ => 'Keep',
                        },
                        tone: j.str('mark') == 'remove' ? Tone.danger : Tone.success,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Space.x4),
            if (removed.isNotEmpty)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: p.tones.danger),
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        final ok = await runCall(
                          context,
                          system: widget.system,
                          verb: 'DELETE',
                          path: _path,
                          label: 'Prune ${widget.storage}',
                          values: {'prune-backups': _rule, 'vmid': ?_vmid},
                          confirm: '${removed.length} backups are deleted for good',
                          destructive: true,
                          typeToConfirm: widget.storage,
                        );
                        if (!context.mounted) return;
                        setState(() => _busy = false);
                        if (ok) Navigator.of(context).pop();
                      },
                child: Text('Delete ${removed.length}'),
              ),
          ],
        ],
      ),
    );
  }
}
