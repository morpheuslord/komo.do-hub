import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/stores.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../forms/call_form_screen.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/charts.dart';
import '../proxmox/proxmox_api.dart';
import '../proxmox/proxmox_client.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/system_data.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/transfer.dart';
import 'backups.dart';
import 'create_guest.dart';
import 'datacenter_areas.dart' show permissionSteps, storageArea;
import 'import_screen.dart';
import 'models.dart';

/// Kinds of content, in the order of the web page.
const contentKinds = <String, (String, IconData)>{
  'backup': ('Backups', Ic.archive),
  'images': ('VM disks', Ic.hardDrive),
  'rootdir': ('Container disks', Ic.hardDrive),
  'iso': ('ISO images', Ic.disc3),
  'vztmpl': ('Templates', Ic.package),
  'import': ('Import', Ic.folderInput),
  'snippets': ('Snippets', Ic.fileCode),
};

/// One storage on one node: how full it is and everything on it.
class StorageScreen extends ConsumerWidget {
  const StorageScreen({super.key, required this.system, required this.node, required this.storage});

  final String system;
  final String node;
  final String storage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = '/nodes/$node/storage/${Uri.encodeComponent(storage)}';
    final value = watchGet(ref, system, '$base/status');
    final access = watchAccess(ref, system);
    final j = J.of(value.value);
    final kinds = [
      for (final k in contentKinds.keys)
        if (j.str('content').split(',').contains(k)) k,
    ];
    return DefaultTabController(
      key: ValueKey(kinds.length),
      length: kinds.length + 1,
      child: Scaffold(
        appBar: AppBar(
          title: Text(storage),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'Overview'),
              for (final k in kinds) Tab(text: contentKinds[k]!.$1),
            ],
          ),
        ),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, '$base/status'),
          builder: (context, _) => TabBarView(
            children: [
              _Overview(system: system, node: node, storage: storage, status: j, access: access),
              for (final k in kinds)
                ContentView(system: system, node: node, storage: storage, content: k, type: j.str('type')),
            ],
          ),
        ),
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.system,
    required this.node,
    required this.storage,
    required this.status,
    required this.access,
  });

  final String system;
  final String node;
  final String storage;
  final J status;
  final SystemAccess access;

  @override
  Widget build(BuildContext context) {
    final j = status, ok = flag(j, 'active');
    final percent = j.number('total') <= 0 ? null : j.number('used') / j.number('total') * 100;
    return ListView(
      padding: pagePadding,
      children: [
        Center(
          child: DrawingView(
            StoresDrawing([StoreFigure(name: storage, percent: percent, ok: ok, shared: flag(j, 'shared'))]),
            maxWidth: 220,
          ),
        ),
        const SizedBox(height: Space.x3),
        if (!ok)
          InlineNotice(
            flag(j, 'enabled', true) ? '$node can’t reach this storage right now' : 'This storage is turned off',
            tone: flag(j, 'enabled', true) ? NoticeTone.danger : NoticeTone.info,
            margin: const EdgeInsets.only(bottom: Space.x3),
          ),
        if (percent != null)
          Panel(
            child: MetricBar(
              label: 'Used',
              percent: percent,
              detail: '${Fmt.bytes(j.number('used'))} of ${Fmt.bytes(j.number('total'))}',
              metric: Metric.disk,
            ),
          ),
        const SizedBox(height: Space.x3),
        FactsPanel([
          ('Type', j.str('type')),
          ('Holds', [for (final c in j.str('content').split(',')) contentKinds[c]?.$1 ?? c].join(', ')),
          ('Free', Fmt.bytes(j.number('avail'))),
          ('Shared between nodes', flag(j, 'shared') ? 'Yes' : 'No'),
        ]),
        const PageHeader('Over time'),
        RrdPanel(
          system: system,
          path: '/nodes/$node/storage/${Uri.encodeComponent(storage)}/rrddata',
          charts: storageCharts,
        ),
        EntryGroups(
          system: system,
          place: {'node': node, 'storage': storage},
          groups: [
            (
              'More',
              [
                PageEntry(
                  'Settings',
                  Ic.settings2,
                  (s, p) => storageArea.itemPage(s, p, J({'storage': storage, 'type': j.str('type')})),
                  reads: '/storage/{storage}',
                ),
                Area(
                  'Permissions',
                  Ic.lock,
                  '/access/acl',
                  keep: (x, _) => x.str('path') == '/storage/$storage',
                  name: (x) => x.str('ugid'),
                  line: (x) => dots([x.str('roleid'), x.str('type')]),
                  reads: false,
                  edits: false,
                  deletes: false,
                  empty: 'No permissions of its own',
                  steps: permissionSteps,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// Everything of one kind on a storage.
class ContentView extends ConsumerStatefulWidget {
  const ContentView({
    super.key,
    required this.system,
    required this.node,
    required this.storage,
    required this.content,
    required this.type,
  });

  final String system;
  final String node;
  final String storage;
  final String content;
  final String type;

  @override
  ConsumerState<ContentView> createState() => _ContentViewState();
}

class _ContentViewState extends ConsumerState<ContentView> {
  String _filter = '';

  String get _base => '/nodes/${widget.node}/storage/${Uri.encodeComponent(widget.storage)}';
  Place get _place => {'node': widget.node, 'storage': widget.storage};

  void _refresh() => unawaited(refreshGet(ref, widget.system, '$_base/content', {'content': widget.content}));

  @override
  Widget build(BuildContext context) {
    final path = '$_base/content', query = {'content': widget.content};
    final value = watchGet(ref, widget.system, path, query);
    final access = watchAccess(ref, widget.system);
    final names = {
      for (final g in ClusterResources(watchGet(ref, widget.system, '/cluster/resources').value).guests) g.vmid: g.name,
    };
    const tpl = '/nodes/{node}/storage/{storage}';
    final tools = <(IconData, String, VoidCallback)>[
      if (const {'iso', 'vztmpl', 'import'}.contains(widget.content)) ...[
        if (access.can('POST', '$tpl/upload', _place)) (Ic.upload, 'Upload', () => unawaited(_upload())),
        if (access.can('POST', '$tpl/download-url', _place)) (Ic.link, 'Download from a link', _fromUrl),
      ],
      if (widget.content == 'vztmpl') ...[
        if (access.can('POST', '/nodes/{node}/aplinfo', _place))
          (
            Ic.library,
            'Get a template',
            () => openPage<void>(
              context,
              TemplatesScreen(system: widget.system, node: widget.node, storage: widget.storage),
            ).then((_) => _refresh()),
          ),
        if (access.can('POST', '$tpl/oci-registry-pull', _place))
          (Ic.container, 'Pull a container image', _fromRegistry),
      ],
      if (widget.content == 'backup' && access.can('DELETE', '$tpl/prunebackups', _place))
        (
          Ic.scissors,
          'Prune',
          () => openPage<void>(
            context,
            PruneScreen(system: widget.system, node: widget.node, storage: widget.storage),
          ).then((_) => _refresh()),
        ),
    ];
    return SystemBody(
      system: widget.system,
      value: value,
      onRetry: () => refreshGet(ref, widget.system, path, query),
      builder: (context, data) {
        final all = jList(data)..sort(_order);
        final shown = [
          for (final j in all)
            if (_filter.isEmpty ||
                '${j.str('volid')} ${j.str('notes')} ${names[j.integer('vmid')] ?? ''}'.toLowerCase().contains(_filter))
              j,
        ];
        return RefreshIndicator(
          onRefresh: () => refreshGet(ref, widget.system, path, query),
          child: ListView(
            padding: pagePadding,
            children: [
              if (tools.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x3),
                  child: Wrap(
                    spacing: Space.x2,
                    runSpacing: Space.x2,
                    children: [
                      for (final (icon, label, run) in tools)
                        OutlinedButton.icon(onPressed: run, icon: Icon(icon, size: 16), label: Text(label)),
                    ],
                  ),
                ),
              if (all.length > 8)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x2),
                  child: TextField(
                    autocorrect: false,
                    onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
                    decoration: const InputDecoration(
                      hintText: 'Search',
                      prefixIcon: Icon(Ic.search, size: 18),
                      isDense: true,
                    ),
                  ),
                ),
              if (all.isEmpty)
                EmptyState(icon: contentKinds[widget.content]!.$2, title: 'Nothing here yet')
              else if (shown.isEmpty)
                const NoMatches(),
              if (widget.content == 'backup')
                for (final j in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: BackupTile(
                      system: widget.system,
                      node: widget.node,
                      backup: Backup(j, widget.storage, pbs: widget.type == 'pbs'),
                      title: dots([(j.str('vmid')), names[j.integer('vmid')] ?? first(j.str('notes'))]),
                    ),
                  )
              else if (shown.isNotEmpty)
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, j) in shown.indexed) ...[
                        if (i > 0) const Divider(indent: Space.x4),
                        ListTile(
                          contentPadding: const EdgeInsets.only(left: Space.x4, right: Space.x3),
                          title: Text(
                            j.str('name', j.str('volid').split(RegExp('[:/]')).last),
                            style: monoStyle(context, size: 13),
                          ),
                          subtitle: Text(
                            dots([
                              Fmt.bytes(j.number('size')),
                              j.str('format'),
                              if (j.integer('vmid') > 0) '${j.str('vmid')} ${names[j.integer('vmid')] ?? ''}',
                              when(j, 'ctime'),
                            ]),
                            style: context.text.bodySmall,
                          ),
                          trailing: Icon(Ic.chevronRight, size: 18, color: context.palette.textMuted),
                          onTap: () => openPage<void>(context, _volume(j, names)),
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

  int _order(J a, J b) =>
      widget.content == 'backup' ? b.integer('ctime') - a.integer('ctime') : a.str('volid').compareTo(b.str('volid'));

  Widget _volume(J j, Map<int, String> names) => VolumeScreen(
    system: widget.system,
    node: widget.node,
    storage: widget.storage,
    content: widget.content,
    volume: j,
    owner: names[j.integer('vmid')],
    onGone: _refresh,
  );

  Future<void> _upload() async {
    final file = await pickFile(context);
    if (file == null || !mounted) return;
    if (file.size == null) {
      await file.close();
      if (mounted) showMessage(context, 'The size of this file isn’t known. Save it on the phone first');
      return;
    }
    // The server only takes these endings.
    final name = file.name.replaceAll(RegExp('[^A-Za-z0-9_.-]'), '_');
    final ends = switch (widget.content) {
      'iso' => const ['.iso', '.img'],
      'vztmpl' => const ['.tar.gz', '.tar.xz', '.tar.zst', '.tar.bz2', '.tar'],
      _ => const ['.ova', '.qcow2', '.raw', '.vmdk'],
    };
    if (!ends.any(name.toLowerCase().endsWith)) {
      await file.close();
      if (mounted) showMessage(context, 'The name has to end in ${ends.join(', ')}');
      return;
    }
    final check = <String, String>{};
    final yes = await openPage<bool>(
      context,
      FieldsFormScreen(
        system: widget.system,
        title: 'Upload $name',
        submit: 'Upload',
        plan: FormPlan(
          note:
              '${Fmt.bytes(file.size)} go from the phone to ${widget.storage}. Keep the app open until it is done. With '
              'the checksum from the page you got the file from, the server makes sure that nothing changed on the way',
        ),
        fields: const [
          FieldSpec(
            'checksum-algorithm',
            label: 'Kind of checksum',
            kind: FieldKind.choice,
            options: ['md5', 'sha1', 'sha224', 'sha256', 'sha384', 'sha512'],
          ),
          FieldSpec('checksum', label: 'Checksum'),
        ],
        onSubmit: (context, v) async {
          final sum = '${v['checksum'] ?? ''}'.trim(), kind = '${v['checksum-algorithm'] ?? ''}';
          if (sum.isEmpty != kind.isEmpty) {
            showMessage(context, 'A checksum needs its kind');
            return false;
          }
          if (sum.isNotEmpty) check.addAll({'checksum': sum, 'checksum-algorithm': kind});
          return true;
        },
      ),
    );
    if (!(yes ?? false) || !mounted) return file.close();
    final container = ProviderScope.containerOf(context, listen: false);
    final ok = await showTransfer(
      context,
      title: 'Uploading $name',
      run: (report) async {
        final client = await container.read(systemClientProvider(widget.system).future) as ProxmoxClient;
        final answer = await client.upload(
          '$_base/upload',
          fields: {'content': widget.content, ...check},
          fileField: 'filename',
          name: name,
          length: file.size!,
          read: file.read,
          sent: (n) => report(n, file.size),
        );
        if (isUpid(answer)) await followTask(client, '$answer');
      },
    );
    if (ok) container.invalidate(systemQueryProvider);
    if (ok && mounted) showMessage(context, '$name is on ${widget.storage}');
  }

  void _fromUrl() => unawaited(
    openPage<bool>(
      context,
      _UrlScreen(system: widget.system, node: widget.node, storage: widget.storage, content: widget.content),
    ),
  );

  void _fromRegistry() => unawaited(
    openPage<bool>(
      context,
      CallFormScreen(
        system: widget.system,
        verb: 'POST',
        path: '/nodes/{node}/storage/{storage}/oci-registry-pull',
        place: _place,
        title: 'Pull a container image',
        submit: 'Pull',
        plan: FormPlan(
          note: 'Containers can start from an image like docker.io/library/nginx:latest',
          pickers: {
            'reference': (s) async {
              final text = s['reference'] ?? '';
              if (text.isEmpty) return const [];
              final bare = text.contains(RegExp(r':[^/]*$')) ? text.substring(0, text.lastIndexOf(':')) : text;
              final tags = await s.client.get('/nodes/${widget.node}/query-oci-repo-tags', query: {'reference': bare});
              return [for (final t in tags is List ? tags : const <Object?>[]) Choice('$bare:$t', label: '$t')];
            },
          },
        ),
      ),
    ),
  );
}

/// One file or disk on a storage.
class VolumeScreen extends ConsumerWidget {
  const VolumeScreen({
    super.key,
    required this.system,
    required this.node,
    required this.storage,
    required this.content,
    required this.volume,
    required this.onGone,
    this.owner,
  });

  final String system;
  final String node;
  final String storage;
  final String content;
  final J volume;
  final String? owner;
  final VoidCallback onGone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final j = volume, volid = j.str('volid'), name = volid.split(RegExp('[:/]')).last;
    final access = watchAccess(ref, system);
    final place = {'node': node, 'storage': storage, 'volume': volid};
    const tpl = '/nodes/{node}/storage/{storage}/content/{volume}';
    final disk = content == 'images' || content == 'rootdir';
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: ListView(
        padding: pagePadding,
        children: [
          Wrap(
            spacing: Space.x2,
            runSpacing: Space.x2,
            children: [
              if (content == 'vztmpl' && access.can('POST', '/nodes/{node}/lxc', place))
                FilledButton.icon(
                  icon: const Icon(Ic.plus, size: 16),
                  label: const Text('New container from it'),
                  onPressed: () =>
                      openPage<void>(context, CreateContainerScreen(system: system, node: node, template: volid)),
                ),
              if (content == 'import' && access.can('POST', '/nodes/{node}/qemu', place))
                FilledButton.icon(
                  icon: const Icon(Ic.folderInput, size: 16),
                  label: Text(RegExp(r'\.(ova|ovf|vmx)$').hasMatch(volid) ? 'Import the VM' : 'Import into a VM'),
                  onPressed: () => openPage<void>(
                    context,
                    ImportScreen(system: system, node: node, storage: storage, volume: volid),
                  ),
                ),
              if (access.can('DELETE', tpl, place))
                OutlinedButton.icon(
                  icon: const Icon(Ic.trash2, size: 16),
                  label: const Text('Delete'),
                  style: OutlinedButton.styleFrom(foregroundColor: context.palette.tones.danger),
                  onPressed: () async {
                    final ok = await runCall(
                      context,
                      system: system,
                      verb: 'DELETE',
                      path: fillPath(tpl, place),
                      values: const {'delay': 5},
                      label: 'Delete $name',
                      confirm: disk
                          ? 'This disk belongs to ${j.integer('vmid') > 0 ? 'guest ${j.str('vmid')}${owner == null ? ', which is not on this cluster any more' : ' $owner'}' : 'nobody'}. '
                                'Everything on it is lost for good. Detach it in the guest first'
                          : '$name is deleted from $storage for good',
                      destructive: true,
                      typeToConfirm: disk ? (j.integer('vmid') > 0 ? j.str('vmid') : name) : null,
                    );
                    if (ok && context.mounted) {
                      onGone();
                      Navigator.of(context).pop();
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: Space.x4),
          FactsPanel(
            [
              ('Size', Fmt.bytes(j.number('size'))),
              ('Used', j.has('used') ? Fmt.bytes(j.number('used')) : ''),
              ('Format', j.str('format')),
              ('Guest', j.integer('vmid') > 0 ? '${j.str('vmid')} ${owner ?? ''}' : ''),
              ('Based on', j.str('parent')),
              ('Made', when(j, 'ctime')),
              ('Volume', volid),
            ],
            mono: const {'Volume'},
          ),
          if (content == 'snippets') ...[
            const SizedBox(height: Space.x3),
            Text(
              'Proxmox lets nobody read or change snippets from outside. Use the shell of the node',
              style: context.text.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// Lets a node fetch a file itself, after asking the address what it has.
class _UrlScreen extends ConsumerWidget {
  const _UrlScreen({required this.system, required this.node, required this.storage, required this.content});

  final String system;
  final String node;
  final String storage;
  final String content;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FieldsFormScreen(
    system: system,
    title: 'Download from a link',
    submit: 'Look it up',
    fields: const [
      FieldSpec('url', label: 'Link', optional: false, hint: 'https://…'),
      FieldSpec('verify-certificates', kind: FieldKind.boolean, label: 'Check the certificate'),
    ],
    preset: const {'verify-certificates': true},
    plan: const FormPlan(note: 'The node downloads the file itself, so the phone’s connection doesn’t matter'),
    onSubmit: (context, v) async {
      final J meta;
      try {
        final client = await ref.read(systemClientProvider(system).future);
        meta = J.of(
          await client.send(
            'GET',
            '/nodes/$node/query-url-metadata',
            query: {'url': v['url'], 'verify-certificates': v['verify-certificates'] == true ? 1 : 0},
            timeout: const Duration(seconds: 60),
          ),
        );
      } on SystemException catch (e) {
        if (context.mounted) showMessage(context, e.message);
        return false;
      }
      if (!context.mounted) return false;
      final ok = await openPage<bool>(
        context,
        CallFormScreen(
          system: system,
          verb: 'POST',
          path: '/nodes/{node}/storage/{storage}/download-url',
          place: {'node': node, 'storage': storage},
          title: 'Download from a link',
          submit: 'Download',
          fixed: {'url': v['url'], 'content': content, 'verify-certificates': v['verify-certificates'] == true ? 1 : 0},
          preset: {'filename': meta.str('filename')},
          plan: FormPlan(
            note: '${meta.str('mimetype')}, ${Fmt.bytes(meta.number('size'))}',
            groups: const [
              FormGroup('File', ['filename', 'checksum-algorithm', 'checksum', 'compression']),
            ],
          ),
        ),
      );
      return ok ?? false;
    },
  );
}

/// The templates Proxmox offers, by their section.
class TemplatesScreen extends ConsumerStatefulWidget {
  const TemplatesScreen({super.key, required this.system, required this.node, required this.storage});

  final String system;
  final String node;
  final String storage;

  @override
  ConsumerState<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends ConsumerState<TemplatesScreen> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final path = '/nodes/${widget.node}/aplinfo';
    return Scaffold(
      appBar: AppBar(title: const Text('Templates')),
      body: SystemBody(
        system: widget.system,
        value: watchGet(ref, widget.system, path),
        onRetry: () => refreshGet(ref, widget.system, path),
        builder: (context, data) {
          final rows =
              [
                for (final j in jList(data))
                  if (_filter.isEmpty || '${j.str('template')} ${j.str('headline')}'.toLowerCase().contains(_filter)) j,
              ]..sort(
                (a, b) =>
                    '${a.str('section')} ${a.str('template')}'.compareTo('${b.str('section')} ${b.str('template')}'),
              );
          return Column(
            children: [
              ListFilterField(
                hint: 'Search templates',
                onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
              ),
              Expanded(
                child: rows.isEmpty
                    ? const EmptyState(
                        icon: Ic.library,
                        title: 'No templates',
                        message: 'The node reads the list once a day. It needs the internet for that',
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: Space.x12),
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final j = rows[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: Space.x4),
                            title: Text(j.str('template'), style: monoStyle(context, size: 13)),
                            subtitle: Text(
                              dots([j.str('headline'), j.str('version'), j.str('section')]),
                              maxLines: 2,
                              style: context.text.bodySmall,
                            ),
                            trailing: const Icon(Ic.download, size: 18),
                            onTap: () => runCall(
                              context,
                              system: widget.system,
                              verb: 'POST',
                              path: path,
                              label: 'Download ${j.str('template')}',
                              values: {'storage': widget.storage, 'template': j.str('template')},
                              confirm: first(j.str('description', j.str('headline'))),
                              confirmLabel: 'Download',
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Storages of a cluster or a node, drawn and listed.
class StoragesView extends StatelessWidget {
  const StoragesView({super.key, required this.system, required this.storages, this.open});

  final String system;
  final List<StorageRow> storages;

  /// Another page for one of them than the usual.
  final Widget Function(StorageRow s)? open;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (storages.isNotEmpty)
          Center(
            child: DrawingView(
              StoresDrawing([
                for (final s in storages)
                  StoreFigure(name: s.name, percent: s.total <= 0 ? null : s.percent, ok: s.ok, shared: s.shared),
              ]),
            ),
          ),
        const SizedBox(height: Space.x3),
        for (final s in storages)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.x2),
            child: Panel(
              onTap: () => openPage<void>(
                context,
                open?.call(s) ?? StorageScreen(system: system, node: s.node, storage: s.name),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (s.ok)
                    MetricBar(
                      label: s.name,
                      percent: s.percent,
                      detail: '${Fmt.bytes(s.used)} of ${Fmt.bytes(s.total)}',
                      metric: Metric.disk,
                    )
                  else
                    Row(
                      children: [
                        Expanded(child: Text(s.name)),
                        const StatusLabel('', text: 'Can’t be reached', tone: Tone.danger, dense: true),
                      ],
                    ),
                  const SizedBox(height: Space.x1),
                  Text(
                    dots([
                      s.type,
                      s.shared ? 'shared' : 'on ${s.node}',
                      for (final c in s.content) contentKinds[c]?.$1.toLowerCase() ?? c,
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall!.copyWith(color: p.textMuted),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
