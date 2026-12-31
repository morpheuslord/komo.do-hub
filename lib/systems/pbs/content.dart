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
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/form_model.dart';
import '../proxmox/archive_screen.dart';
import '../proxmox/tasks/task_screen.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/notes_screen.dart';
import '../ui/pages.dart';
import '../ui/transfer.dart';
import 'models.dart';

String _d(String store) => '/admin/datastore/${Uri.encodeComponent(store)}';

const _t = '/admin/datastore/{store}';

/// The backups of a datastore: its namespaces, and the groups in the one
/// that is open.
class ContentView extends ConsumerStatefulWidget {
  const ContentView({super.key, required this.system, required this.store});

  final String system;
  final String store;

  @override
  ConsumerState<ContentView> createState() => _ContentViewState();
}

class _ContentViewState extends ConsumerState<ContentView> {
  String _ns = '';
  String _filter = '';

  void _open(String ns) => setState(() => _ns = ns);

  @override
  Widget build(BuildContext context) {
    final d = _d(widget.store), system = widget.system, place = {'store': widget.store};
    final spacesQuery = {'max-depth': 1, if (_ns.isNotEmpty) 'parent': _ns};
    final spaces = [
      for (final j in jList(watchGet(ref, system, '$d/namespace', spacesQuery).value))
        if (j.str('ns') != _ns) j.str('ns'),
    ]..sort();
    final value = watchGet(ref, system, '$d/groups', inNs(_ns));
    final access = watchAccess(ref, system);
    final steps = [
      for (final s in _nsSteps(widget.store, _ns))
        if (access.can(s.verb, s.path, place)) s,
    ];
    Future<void> refresh() => Future.wait([
      refreshGet(ref, system, '$d/groups', inNs(_ns)),
      refreshGet(ref, system, '$d/namespace', spacesQuery),
    ]);
    return PopScope(
      canPop: _ns.isEmpty,
      onPopInvokedWithResult: (did, _) {
        if (!did) _open(_ns.contains('/') ? _ns.substring(0, _ns.lastIndexOf('/')) : '');
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: ListFilterField(
                  hint: 'Search backups',
                  onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
                ),
              ),
              if (steps.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: Space.x2),
                  child: PopupMenuButton<AreaStep>(
                    tooltip: 'More',
                    icon: const Icon(Ic.ellipsisVertical, size: 20),
                    onSelected: (s) => runStep(
                      context,
                      system: system,
                      step: s,
                      place: place,
                      item: J({'ns': _ns}),
                      name: _ns.isEmpty ? widget.store : _ns.split('/').last,
                    ),
                    itemBuilder: (_) => [for (final s in steps) PopupMenuItem(value: s, child: Text(s.label))],
                  ),
                ),
            ],
          ),
          if (_ns.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              padding: const EdgeInsets.symmetric(horizontal: Space.x3),
              child: Row(
                children: [
                  TextButton(onPressed: () => _open(''), child: Text(widget.store)),
                  for (final (i, part) in _ns.split('/').indexed) ...[
                    Icon(Ic.chevronRight, size: 14, color: context.palette.textMuted),
                    TextButton(onPressed: () => _open(_ns.split('/').take(i + 1).join('/')), child: Text(part)),
                  ],
                ],
              ),
            ),
          Expanded(
            child: SystemBody(
              system: system,
              value: value,
              onRetry: refresh,
              builder: (context, data) {
                final groups = jList(data)..sort((a, b) => b.integer('last-backup') - a.integer('last-backup'));
                final shown = [
                  for (final g in groups)
                    if (_filter.isEmpty ||
                        '${g.str('backup-type')}/${g.str('backup-id')} ${g.str('owner')} ${g.str('comment')}'
                            .toLowerCase()
                            .contains(_filter))
                      g,
                ];
                return RefreshIndicator(
                  onRefresh: refresh,
                  child: ListView(
                    padding: pagePadding,
                    children: [
                      if (spaces.isNotEmpty) ...[
                        LinkPanel([for (final s in spaces) LinkRow(Ic.folder, s.split('/').last, () => _open(s))]),
                        const SizedBox(height: Space.x3),
                      ],
                      if (groups.isEmpty && spaces.isEmpty)
                        const EmptyState(
                          icon: Ic.archive,
                          title: 'No backups here',
                          message: 'Backups show up here once a Proxmox server or a client sends some',
                        )
                      else if (shown.isEmpty && groups.isNotEmpty)
                        const NoMatches(),
                      for (final g in shown)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.x2),
                          child: _GroupTile(system: system, store: widget.store, ns: _ns, group: g),
                        ),
                    ],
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

List<AreaStep> _nsSteps(String store, String ns) => [
  AreaStep(
    'New namespace',
    Ic.folderPlus,
    'POST',
    '$_t/namespace',
    plan: const FormPlan(hidden: {'parent'}),
    values: (j) => {if (ns.isNotEmpty) 'parent': ns},
    submit: 'Create',
  ),
  AreaStep(
    'Verify all of it',
    Ic.shieldCheck,
    'POST',
    '$_t/verify',
    plan: const FormPlan(
      groups: [
        FormGroup('Verify', ['ignore-verified', 'outdated-after', 'max-depth']),
      ],
      hidden: {'backup-id', 'backup-type', 'backup-time', 'ns'},
    ),
    values: (_) => inNs(ns),
    preset: (_) => const {'ignore-verified': true, 'outdated-after': 30},
    submit: 'Verify',
  ),
  AreaStep(
    'Prune all of it',
    Ic.scissors,
    'POST',
    '$_t/prune-datastore',
    plan: const FormPlan(
      note:
          'Every backup these numbers don’t keep is removed for good. Leave the dry run on first: the task’s log then '
          'says what would go',
      groups: [
        FormGroup('Keep', ['keep-last', 'keep-hourly', 'keep-daily', 'keep-weekly', 'keep-monthly', 'keep-yearly']),
        FormGroup('How', ['dry-run', 'max-depth']),
      ],
      hidden: {'ns'},
    ),
    values: (_) => inNs(ns),
    preset: (_) => const {'dry-run': true},
    confirmFor: (v) => v['dry-run'] == true || v['dry-run'] == 1
        ? null
        : 'Every backup in $store${ns.isEmpty ? '' : ', namespace $ns,'} that these numbers don’t keep is lost for good. '
              'Only protected ones stay',
    destructive: true,
    typed: true,
    submit: 'Prune',
  ),
  if (ns.isNotEmpty) ...[
    AreaStep(
      'Move the namespace',
      Ic.folderInput,
      'POST',
      '$_t/move-namespace',
      plan: const FormPlan(hidden: {'ns'}),
      values: (_) => {'ns': ns},
      preset: (_) => const {'delete-source': true, 'merge-groups': true},
      submit: 'Move',
    ),
    AreaStep(
      'Remove the namespace',
      Ic.trash2,
      'DELETE',
      '$_t/namespace',
      plan: const FormPlan(hidden: {'ns', 'error-on-protected'}),
      values: (_) => {'ns': ns},
      confirm: (_) =>
          'With its groups, every backup in “$ns” and in all namespaces below it is lost for good. Without them only an '
          'empty namespace can be removed',
      destructive: true,
      typed: true,
      submit: 'Remove',
    ),
  ],
];

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.system, required this.store, required this.ns, required this.group});

  final String system;
  final String store;
  final String ns;
  final J group;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, type = group.str('backup-type');
    return Panel(
      onTap: () => openPage<void>(context, GroupScreen(system: system, store: store, ns: ns, group: group)),
      child: Row(
        children: [
          Icon(
            switch (type) {
              'vm' => Ic.monitor,
              'ct' => Ic.container,
              _ => Ic.server,
            },
            size: 18,
            color: p.textSecondary,
          ),
          const SizedBox(width: Space.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dots(['${typeWord(type)} ${group.str('backup-id')}', first(group.str('comment'))]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  dots([
                    'last ${Fmt.ago(group.integer('last-backup') * 1000)}',
                    '${group.integer('backup-count')} kept',
                    group.str('owner'),
                  ]),
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
          Icon(Ic.chevronRight, size: 18, color: p.textMuted),
        ],
      ),
    );
  }
}

/// All backups of one guest or host.
class GroupScreen extends ConsumerWidget {
  const GroupScreen({super.key, required this.system, required this.store, required this.ns, required this.group});

  final String system;
  final String store;
  final String ns;
  final J group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = {'backup-type': group.str('backup-type'), 'backup-id': group.str('backup-id'), ...inNs(ns)};
    final title = '${typeWord(group.str('backup-type'))} ${group.str('backup-id')}';
    final path = '${_d(store)}/snapshots';
    final value = watchGet(ref, system, path, id);
    final access = watchAccess(ref, system);
    final place = {'store': store};
    final idKeys = id.keys.toSet();
    final steps = [
      AreaStep(
        'Verify',
        Ic.shieldCheck,
        'POST',
        '$_t/verify',
        values: (_) => {...id, 'ignore-verified': true, 'outdated-after': 29},
      ),
      AreaStep.open(
        'Prune',
        Ic.scissors,
        (s, p, _) => PbsPruneScreen(system: s, store: store, id: id, title: title),
        when: (_) => access.can('POST', '$_t/prune', place),
      ),
      AreaStep.open(
        'Notes',
        Ic.notebookPen,
        (s, p, _) => NotesScreen(
          system: s,
          path: '${_d(store)}/group-notes',
          field: '',
          send: 'notes',
          clears: false,
          query: id,
        ),
        when: (_) => access.can('GET', '$_t/group-notes', place),
      ),
      AreaStep(
        'Change the owner',
        Ic.userRoundCog,
        'POST',
        '$_t/change-owner',
        plan: FormPlan(
          note: 'Only its owner can add backups to a group. With the wrong one the next backup fails',
          hidden: idKeys,
        ),
        values: (_) => id,
        submit: 'Change',
      ),
      AreaStep(
        'Move to a namespace',
        Ic.folderInput,
        'POST',
        '$_t/move-group',
        plan: FormPlan(
          groups: const [
            FormGroup('Where to', ['target-ns', 'merge-group']),
          ],
          hidden: idKeys,
          tweaks: {
            'target-ns': (f) => f.copyWith(label: 'Namespace', help: 'Empty for the root'),
            'merge-group': (f) => f.copyWith(label: 'Join with a group of the same name there'),
          },
        ),
        values: (_) => id,
        submit: 'Move',
      ),
      AreaStep(
        'Remove',
        Ic.trash2,
        'DELETE',
        '$_t/groups',
        values: (_) => {...id, 'error-on-protected': false},
        confirm: (_) =>
            'Every backup of $title in this namespace is lost for good, except protected ones. The space comes back with '
            'the next garbage collection',
        destructive: true,
        typed: true,
      ),
    ].where((s) => s.page != null ? (s.when?.call(const J({})) ?? true) : access.can(s.verb, s.path, place)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, id),
        builder: (context, data) {
          final all = [for (final j in jList(data)) Snapshot(j)]..sort((a, b) => b.time - a.time);
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path, id),
            child: ListView(
              padding: pagePadding,
              children: [
                StepBar(system: system, steps: steps, place: place, item: const J({}), name: title),
                const SizedBox(height: Space.x4),
                FactsPanel([
                  ('Owner', all.firstOrNull?.j.str('owner') ?? group.str('owner')),
                  ('Backups', '${all.length}'),
                  ('Newest', all.isEmpty ? '' : Fmt.dateTime(all.first.time * 1000)),
                  ('Oldest', all.length < 2 ? '' : Fmt.dateTime(all.last.time * 1000)),
                ]),
                const PageHeader('Backups'),
                if (all.isEmpty) Text('None', style: context.text.bodySmall),
                for (final s in all)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: _SnapshotTile(system: system, store: store, ns: ns, snapshot: s),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SnapshotTile extends StatelessWidget {
  const _SnapshotTile({required this.system, required this.store, required this.ns, required this.snapshot});

  final String system;
  final String store;
  final String ns;
  final Snapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, s = snapshot;
    final (words, tone) = s.verified;
    return Panel(
      onTap: () => openPage<void>(context, SnapshotScreen(system: system, store: store, ns: ns, snapshot: s)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  Fmt.dateTime(s.time * 1000),
                  style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (flag(s.j, 'protected')) Icon(Ic.shield, size: 14, color: p.textSecondary, semanticLabel: 'Protected'),
              if (s.encrypted)
                Padding(
                  padding: const EdgeInsets.only(left: Space.x2),
                  child: Icon(Ic.lock, size: 14, color: p.textSecondary, semanticLabel: 'Encrypted'),
                ),
              const SizedBox(width: Space.x2),
              Text(
                s.unfinished ? '' : Fmt.bytes(s.j.number('size')),
                style: monoStyle(context, size: 12, color: p.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 2),
          StatusLabel('', dense: true, text: words, tone: tone),
          if (s.j.str('comment').isNotEmpty)
            Text(
              first(s.j.str('comment')),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// One backup: what is in it, whether it is sound, and what can be done with
/// it.
class SnapshotScreen extends ConsumerWidget {
  const SnapshotScreen({
    super.key,
    required this.system,
    required this.store,
    required this.ns,
    required this.snapshot,
  });

  final String system;
  final String store;
  final String ns;
  final Snapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = _d(store), place = {'store': store};
    final group = {'backup-type': snapshot.j.str('backup-type'), 'backup-id': snapshot.j.str('backup-id'), ...inNs(ns)};
    // From the list it came from, so a change shows at once.
    final s =
        [
          for (final j in jList(watchGet(ref, system, '$d/snapshots', group).value))
            if (j.integer('backup-time') == snapshot.time) Snapshot(j),
        ].firstOrNull ??
        snapshot;
    final id = {...s.id, ...inNs(ns)};
    final access = watchAccess(ref, system);
    final p = context.palette;
    final (words, tone) = s.verified;
    final protected = flag(s.j, 'protected');
    final upid = s.j.obj('verification').str('upid');
    final browse = access.can('GET', '$_t/catalog', place) && !s.encrypted;
    final steps = [
      AreaStep('Verify', Ic.shieldCheck, 'POST', '$_t/verify', values: (_) => {...id, 'ignore-verified': false}),
      AreaStep(
        protected ? 'Stop protecting' : 'Protect',
        protected ? Ic.shieldOff : Ic.shield,
        'PUT',
        '$_t/protected',
        values: (_) => {...id, 'protected': !protected},
        confirm: protected ? (_) => 'Pruning may remove it again' : null,
        done: protected ? 'No longer protected' : 'Protected from pruning and removal',
      ),
      AreaStep.open(
        'Notes',
        Ic.notebookPen,
        (sys, p, _) => NotesScreen(system: sys, path: '$d/notes', field: '', send: 'notes', clears: false, query: id),
      ),
      if (upid.isNotEmpty)
        AreaStep.open('Verify log', Ic.scrollText, (sys, p, _) => TaskScreen(system: sys, upid: upid)),
      if (!protected)
        AreaStep(
          'Remove',
          Ic.trash2,
          'DELETE',
          '$_t/snapshots',
          values: (_) => id,
          confirm: (_) =>
              'This backup of ${snapshot.j.str('backup-type')}/${snapshot.j.str('backup-id')} is lost for good. The space comes back with the next garbage collection',
          destructive: true,
          done: 'Removed',
        ),
    ].where((x) => x.page != null || access.can(x.verb, x.path, place)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(Fmt.dateTime(s.time * 1000))),
      body: ListView(
        padding: pagePadding,
        children: [
          StatusLabel('', text: words, tone: tone),
          const SizedBox(height: Space.x3),
          StepBar(system: system, steps: steps, place: place, item: s.j, name: Fmt.dateTime(s.time * 1000)),
          const SizedBox(height: Space.x4),
          FactsPanel(
            [
              ('Name', s.name),
              ('Namespace', ns),
              ('Size', s.unfinished ? '' : Fmt.bytes(s.j.number('size'))),
              ('Owner', s.j.str('owner')),
              ('Encryption', s.crypt),
              ('Key', s.j.str('fingerprint')),
              ('Protected', protected ? 'Yes' : ''),
              ('Notes', s.j.str('comment')),
            ],
            mono: const {'Name', 'Key'},
          ),
          if (browse && s.files.any((f) => _isArchive(f.str('filename')))) ...[
            const SizedBox(height: Space.x3),
            LinkPanel([
              LinkRow(
                Ic.folderOpen,
                'Look into it',
                () => openPage<void>(
                  context,
                  ArchiveScreen(system: system, list: '$d/catalog', download: '$d/pxar-file-download', query: id),
                ),
                subtitle: 'Save single files or folders to the phone',
              ),
            ]),
          ],
          const PageHeader('Files'),
          Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, f) in s.files.indexed) ...[
                  if (i > 0) const Divider(indent: Space.x4),
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: Space.x4, right: Space.x1),
                    title: Text(fileWords(f.str('filename')), style: context.text.bodyMedium),
                    subtitle: Text(
                      dots([
                        f.str('filename'),
                        if (f.has('size')) Fmt.bytes(f.number('size')),
                        if (f.str('crypt-mode') == 'encrypt') 'encrypted',
                      ]),
                      style: context.text.bodySmall,
                    ),
                    trailing: !access.can('GET', '$_t/download', place)
                        ? null
                        : IconButton(
                            tooltip: 'Save to the phone',
                            icon: Icon(Ic.download, size: 18, color: p.textSecondary),
                            onPressed: () => unawaited(_save(context, f, id)),
                          ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static bool _isArchive(String name) => name.endsWith('.pxar.didx') || name.endsWith('.mpxar.didx');

  /// Decoded where the server can, and as it is stored when it is encrypted.
  Future<void> _save(BuildContext context, J file, Map<String, Object?> id) async {
    final name = file.str('filename'), locked = file.str('crypt-mode') == 'encrypt';
    if (file.number('size') > 512 * 1024 * 1024) {
      final ok = await confirmAction(
        context,
        title: 'Save ${Fmt.bytes(file.number('size'))}?',
        message: 'It is loaded whole and can take long. It stops when you close the app',
        confirmLabel: 'Save',
      );
      if (!ok || !context.mounted) return;
    }
    await downloadTo(
      context,
      system: system,
      path: '${_d(store)}/${locked ? 'download' : 'download-decoded'}',
      query: {...id, 'file-name': name},
      name: locked ? name : name.replaceFirst(RegExp(r'\.(didx|fidx|blob)$'), ''),
    );
  }
}

String fileWords(String name) {
  if (name == 'index.json.blob') return 'Index';
  if (name == 'client.log.blob') return 'Backup log';
  if (name.startsWith('catalog.pcat1')) return 'File list';
  if (name.startsWith('qemu-server.conf') || name.startsWith('pct.conf')) return 'Settings of the guest';
  if (name.startsWith('fw.conf')) return 'Firewall rules';
  final short = name.replaceFirst(RegExp(r'(\.img)?\.(didx|fidx|blob)$'), '');
  if (name.endsWith('.fidx')) return 'Disk ${short.replaceFirst('drive-', '')}';
  if (name.contains('pxar')) return 'Files of ${short.replaceFirst(RegExp(r'\.[mp]?pxar$'), '')}';
  return short;
}

/// Which backups of a group the numbers would keep, before it removes the
/// others.
class PbsPruneScreen extends ConsumerStatefulWidget {
  const PbsPruneScreen({super.key, required this.system, required this.store, required this.id, required this.title});

  final String system;
  final String store;
  final Map<String, Object?> id;
  final String title;

  @override
  ConsumerState<PbsPruneScreen> createState() => _PbsPruneScreenState();
}

class _PbsPruneScreenState extends ConsumerState<PbsPruneScreen> {
  static const _keeps = ['keep-last', 'keep-hourly', 'keep-daily', 'keep-weekly', 'keep-monthly', 'keep-yearly'];
  final _numbers = {for (final k in _keeps) k: TextEditingController()};
  List<J>? _plan;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in _numbers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, Object?> get _rule => {
    for (final e in _numbers.entries)
      if ((int.tryParse(e.value.text.trim()) ?? 0) > 0) e.key: int.parse(e.value.text.trim()),
  };

  String get _path => '${_d(widget.store)}/prune';

  Future<void> _preview() async {
    if (_rule.isEmpty) {
      showMessage(context, 'Say how many to keep. With nothing filled in, all are kept');
      return;
    }
    setState(() => _busy = true);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final got = jList(await client.post(_path, body: {...widget.id, ..._rule, 'dry-run': true}));
      if (mounted) setState(() => _plan = got..sort((a, b) => b.integer('backup-time') - a.integer('backup-time')));
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(int count) async {
    setState(() => _busy = true);
    final ok = await runCall(
      context,
      system: widget.system,
      verb: 'POST',
      path: _path,
      label: 'Prune ${widget.title}',
      confirm: '$count backups of ${widget.title} are lost for good',
      confirmLabel: 'Prune',
      destructive: true,
      typeToConfirm: widget.title,
      values: {...widget.id, ..._rule, 'use-task': true},
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, plan = _plan;
    final gone = plan?.where((j) => !flag(j, 'keep', true) && !flag(j, 'protected')).length ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text('Prune ${widget.title}')),
      body: ListView(
        padding: pagePadding,
        children: [
          Text(
            'Keeps the newest backup of each hour, day, week and so on. Protected ones always stay',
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
          const SizedBox(height: Space.x3),
          OutlinedButton(onPressed: _busy ? null : _preview, child: const Text('Show what would go')),
          if (plan != null) ...[
            PageHeader('$gone of ${plan.length} would be removed'),
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (i, j) in plan.indexed) ...[
                    if (i > 0) const Divider(indent: Space.x4),
                    KeyValueRow(
                      when(j, 'backup-time'),
                      '',
                      valueWidget: StatusLabel(
                        '',
                        dense: true,
                        text: flag(j, 'protected') ? 'Protected' : (flag(j, 'keep', true) ? 'Keep' : 'Remove'),
                        tone: flag(j, 'keep', true) || flag(j, 'protected') ? Tone.success : Tone.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Space.x4),
            if (gone > 0)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: p.tones.danger),
                onPressed: _busy ? null : () => _run(gone),
                child: Text('Remove $gone'),
              ),
          ],
        ],
      ),
    );
  }
}
