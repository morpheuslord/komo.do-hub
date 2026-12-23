import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/resources.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../router.dart';
import '../../state/actions.dart';
import '../../state/data.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/async_body.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/resource_tile.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../stacks/stack_detail_screen.dart';
import '../updates/update_row.dart';
import 'resource_list_screen.dart';

/// One build, repo, procedure, action, sync, swarm, builder or alerter: its
/// state, the steps that run it, what Komodo knows about it, its
/// configuration with secrets hidden, and what ran on it lately.
class ResourceDetailScreen extends ConsumerWidget {
  const ResourceDetailScreen({super.key, required this.kind, required this.id});

  final ResourceKind kind;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final getQuery = Query(kind.getRequest, {kind.param: id});
    final full = ref.watch(queryProvider(getQuery));
    final list = ref.watch(resourcesProvider(kind));
    final res = J.of(full.value);
    final resId = res.oid().isNotEmpty ? res.oid() : id;
    final item = list.value?.where((r) => r.id == resId || r.id == id).firstOrNull;
    final name = res.strOrNull('name') ?? item?.name ?? kind.singular;

    Future<void> refresh() async {
      await Future.wait([
        ref.read(queryProvider(getQuery).notifier).refresh(),
        ref.read(queryProvider(Query(kind.listRequest)).notifier).refresh(),
        ref.read(queryProvider(_updatesQuery(kind, resId)).notifier).refresh(),
        if (kind == ResourceKind.build) ref.read(queryProvider(_versionsQuery(resId)).notifier).refresh(),
      ]);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (res.raw.isNotEmpty)
            IconButton(
              tooltip: 'Copy id',
              icon: const Icon(Ic.copy, size: 20),
              onPressed: () => copyToClipboard(context, resId, what: 'Id'),
            ),
          if (res.raw.isNotEmpty)
            _ResourceMenu(item: item ?? ResourceItem(kind, J({'id': resId, 'name': name, 'info': <String, dynamic>{}})))
          else
            const SizedBox(width: Space.x1),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: AsyncBody(
          value: full,
          onRetry: refresh,
          builder: (context, raw, notice) {
            final r = J.of(raw);
            if (r.raw.isEmpty) {
              return EmptyState(
                icon: resourceIcon(kind),
                title: '${kind.singular} not found',
                message: 'It may have been deleted',
              );
            }
            final listItem = item ?? ResourceItem(kind, J({'id': resId, 'name': name, 'info': <String, dynamic>{}}));
            final executions = listItem.template ? const <ExecutionItem>[] : _executions(listItem, r);
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: Space.x10),
              children: [
                ?notice,
                _Header(item: listItem, resource: r),
                if (executions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, 0),
                    child: ExecutionBar(items: executions),
                  ),
                ..._notices(listItem, r),
                _Details(item: listItem, resource: r, id: resId),
                if (kind == ResourceKind.procedure) _Stages(config: r.obj('config')),
                if (kind == ResourceKind.build) _Versions(buildId: resId),
                _ConfigSection(config: r.obj('config')),
                _RecentUpdates(kind: kind, id: resId),
              ],
            );
          },
        ),
      ),
    );
  }
}

Query _updatesQuery(ResourceKind kind, String id) => Query('ListUpdates', {
  'query': {'target.type': kind.type, 'target.id': id},
  'page': 0,
});

Query _versionsQuery(String buildId) => Query('ListBuildVersions', {'build': buildId, 'limit': 10});

/// The main steps of each type, the first one primary.
List<ExecutionItem> _executions(ResourceItem item, J r) {
  final id = item.id;
  final n = item.name;
  final config = r.obj('config');
  switch (item.kind) {
    case ResourceKind.build:
      return [
        ExecutionItem(Execution(type: 'RunBuild', params: {'build': id}, label: 'Build $n'), Ic.hammer, primary: true),
        if (item.state == 'Building')
          ExecutionItem(
            Execution(
              type: 'CancelBuild',
              params: {'build': id},
              label: 'Cancel build of $n',
              confirm: 'The running build of $n stops. No new image is pushed',
              destructive: true,
            ),
            Ic.circleStop,
          ),
      ];
    case ResourceKind.repo:
      final server = item.serverId ?? config.strOrNull('server_id');
      final builder = item.info.strOrNull('builder_id') ?? config.strOrNull('builder_id');
      final items = <ExecutionItem>[
        if (server != null && server.isNotEmpty) ...[
          ExecutionItem(Execution(type: 'PullRepo', params: {'repo': id}, label: 'Pull $n'), Ic.download),
          ExecutionItem(
            Execution(
              type: 'CloneRepo',
              params: {'repo': id},
              label: 'Clone $n',
              confirm:
                  'The folder of $n on its server is removed and cloned again from the repo. '
                  'Changes made in that folder are lost',
              destructive: true,
            ),
            Ic.folderGit2,
          ),
        ],
        if (builder != null && builder.isNotEmpty)
          ExecutionItem(Execution(type: 'BuildRepo', params: {'repo': id}, label: 'Build $n'), Ic.hammer),
        if (item.state == 'Building')
          ExecutionItem(
            Execution(
              type: 'CancelRepoBuild',
              params: {'repo': id},
              label: 'Cancel build of $n',
              confirm: 'The running build of $n stops',
              destructive: true,
            ),
            Ic.circleStop,
          ),
      ];
      if (items.isEmpty) return items;
      return [
        ExecutionItem(items.first.execution, items.first.icon, primary: !items.first.execution.destructive),
        ...items.skip(1),
      ];
    case ResourceKind.procedure:
      return [
        ExecutionItem(
          Execution(
            type: 'RunProcedure',
            params: {'procedure': id},
            label: 'Run $n',
            confirm: 'Every stage of $n runs in order. Each stage starts once the one before it finishes',
          ),
          Ic.play,
          primary: true,
        ),
      ];
    case ResourceKind.action:
      return [
        ExecutionItem(
          Execution(
            type: 'RunAction',
            params: {'action': id},
            label: 'Run $n',
            confirm: 'The script of $n runs on Komodo Core with its saved arguments',
          ),
          Ic.play,
          primary: true,
        ),
      ];
    case ResourceKind.sync:
      return [
        ExecutionItem(
          Execution(type: 'RunSync', params: {'sync': id}, label: 'Sync $n', confirm: syncConfirm(n)),
          Ic.refreshCw,
          primary: true,
        ),
      ];
    case ResourceKind.alerter:
      return [
        ExecutionItem(
          Execution(
            type: 'TestAlerter',
            params: {'alerter': id},
            label: 'Test $n',
            confirm: 'Komodo sends a test alert through $n to its endpoint, so everyone who reads it sees one message',
          ),
          Ic.send,
          primary: true,
        ),
      ];
    default:
      return const [];
  }
}

/// The kinds the app deletes. Servers and swarms hold other resources, so
/// they're deleted in Komodo itself.
const _deletable = {
  ResourceKind.build,
  ResourceKind.repo,
  ResourceKind.procedure,
  ResourceKind.action,
  ResourceKind.sync,
  ResourceKind.builder,
  ResourceKind.alerter,
};

/// What deleting each kind leaves behind, for the confirmation.
String _deleteMessage(ResourceItem item) {
  final n = item.name;
  final left = switch (item.kind) {
    ResourceKind.build =>
      'Images it pushed stay in their registry, and deployments that run it stop getting new versions',
    ResourceKind.repo => 'The folder it cloned on its server stays',
    ResourceKind.procedure || ResourceKind.action => 'Schedules and webhooks that run it stop',
    ResourceKind.sync => 'The resources it created stay',
    ResourceKind.builder => 'Builds and repos that use it can’t build until you choose another builder',
    ResourceKind.alerter => 'Alerts stop going to its endpoint',
    _ => '',
  };
  return 'Komodo deletes the ${item.kind.singular.toLowerCase()} $n. $left. This can’t be undone';
}

/// Refreshes, cancels and deletes, in the app bar's menu.
class _ResourceMenu extends StatelessWidget {
  const _ResourceMenu({required this.item});

  final ResourceItem item;

  @override
  Widget build(BuildContext context) {
    final id = item.id;
    final n = item.name;
    final running = item.state == 'Running';
    Future<void> refresh(String type, String param) => runWrite<dynamic>(
      context,
      label: 'Refresh $n',
      run: (c) async => (await c.write(type, {param: id})) ?? true,
      done: 'Refreshed $n',
    );
    final items = <(String, IconData, Execution)>[
      if (item.kind == ResourceKind.procedure && running)
        (
          'Cancel run',
          Ic.circleStop,
          Execution(
            type: 'CancelProcedure',
            params: {'procedure': id},
            label: 'Cancel $n',
            confirm: 'The running stage of $n finishes, and the stages after it don’t run',
            destructive: true,
          ),
        ),
      if (item.kind == ResourceKind.action && running)
        (
          'Cancel run',
          Ic.circleStop,
          Execution(
            type: 'CancelAction',
            params: {'action': id},
            label: 'Cancel $n',
            confirm: 'The running script of $n is stopped',
            destructive: true,
          ),
        ),
    ];
    final more = <SheetStep>[
      if (item.kind == ResourceKind.sync)
        SheetStep('Refresh pending changes', Ic.refreshCw, () => refresh('RefreshResourceSyncPending', 'sync')),
      if (item.kind == ResourceKind.build)
        SheetStep('Refresh latest commit', Ic.refreshCw, () => refresh('RefreshBuildCache', 'build')),
      if (item.kind == ResourceKind.repo)
        SheetStep('Refresh latest commit', Ic.refreshCw, () => refresh('RefreshRepoCache', 'repo')),
      if (_deletable.contains(item.kind))
        SheetStep(
          'Delete',
          Ic.trash2,
          () => deleteResource(context, item, message: _deleteMessage(item)),
          destructive: true,
        ),
    ];
    if (items.isEmpty && more.isEmpty) return const SizedBox(width: Space.x1);
    return StepsMenu(items: items, more: more);
  }
}

/// Problems Komodo reports for the resource, above its details.
List<Widget> _notices(ResourceItem item, J r) {
  final info = r.obj('info');
  final out = <Widget>[];
  final schedule = item.info.strOrNull('schedule_error') ?? info.strOrNull('schedule_error');
  if (schedule != null) out.add(InlineNotice('Schedule error: $schedule', tone: NoticeTone.danger));
  final remote = info.strOrNull('remote_error');
  if (remote != null) out.add(InlineNotice('Couldn’t read files from the repo: $remote', tone: NoticeTone.danger));
  final pending = info.strOrNull('pending_error');
  if (pending != null) out.add(InlineNotice('Couldn’t work out pending changes: $pending', tone: NoticeTone.danger));
  if (item.kind == ResourceKind.alerter && !item.info.boolean('enabled', r.obj('config').boolean('enabled', true))) {
    out.add(const InlineNotice('This alerter is disabled, so it sends nothing', tone: NoticeTone.info));
  }
  return out;
}

class _Header extends StatelessWidget {
  const _Header({required this.item, required this.resource});

  final ResourceItem item;
  final J resource;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (state, text) = describeState(item);
    final description = resource.str('description').trim();
    final tags = item.tags;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(child: StatusLabel(state, text: text)),
              if (item.template) ...[const SizedBox(width: Space.x2), const Tag('Template')],
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Text(description, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
          ],
          if (tags.isNotEmpty) ...[
            const SizedBox(height: Space.x2),
            Wrap(spacing: Space.x1, runSpacing: Space.x1, children: [for (final t in tags) Tag(t)]),
          ],
        ],
      ),
    );
  }
}

/// A group of rows in one hairline panel.
class _RowsPanel extends StatelessWidget {
  const _RowsPanel({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Panel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[if (i > 0) const Divider(indent: Space.x4), row],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Details extends ConsumerWidget {
  const _Details({required this.item, required this.resource, required this.id});

  final ResourceItem item;
  final J resource;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = ref.watch(placeNamesProvider);
    final li = item.info;
    final ri = resource.obj('info');
    final cfg = resource.obj('config');
    final rows = <Widget>[];

    String pick(String key) => li.strOrNull(key) ?? ri.strOrNull(key) ?? cfg.strOrNull(key) ?? '';
    int? time(String key) => nonZero(li.intOrNull(key)) ?? nonZero(ri.intOrNull(key));
    void text(String label, String value, {bool mono = false}) {
      if (value.trim().isNotEmpty) rows.add(KeyValueRow(label, value, mono: mono));
    }

    void when(String label, int? ts, {bool future = false}) {
      if (ts == null) return;
      rows.add(_TimeRow(label: label, ts: ts, future: future));
    }

    void commit(String label, String hashKey, String messageKey, {String? note}) {
      final hash = pick(hashKey);
      if (hash.isEmpty) return;
      rows.add(_CommitRow(label: label, hash: hash, message: pick(messageKey), note: note));
    }

    String nameOf(String? id) => id == null || id.isEmpty ? '' : (names[id] ?? id);
    void repo() {
      text('Repo', pick('repo'), mono: true);
      text('Branch', pick('branch'), mono: true);
    }

    switch (item.kind) {
      case ResourceKind.build:
        final version = versionText(li.obj('version')) ?? versionText(cfg.obj('version'));
        if (version != null) text('Version', 'v$version', mono: true);
        repo();
        text('Pinned commit', cfg.str('commit'), mono: true);
        final built = pick('built_hash');
        final latest = pick('latest_hash');
        commit('Built commit', 'built_hash', 'built_message');
        commit(
          'Latest commit',
          'latest_hash',
          'latest_message',
          note: built.isNotEmpty && latest.isNotEmpty && built != latest ? 'Not built yet' : null,
        );
        when('Last built', time('last_built_at'));
        text('Builder', nameOf(cfg.strOrNull('builder_id') ?? li.strOrNull('builder_id')));
        text('Image name', cfg.str('image_name'), mono: true);
        text('Registry', _registries(cfg, li), mono: true);
      case ResourceKind.repo:
        repo();
        text('Server', nameOf(item.serverId ?? cfg.strOrNull('server_id')));
        text('Builder', nameOf(li.strOrNull('builder_id') ?? cfg.strOrNull('builder_id')));
        text('Path', cfg.str('path'), mono: true);
        final cloned = pick('cloned_hash');
        final latest = pick('latest_hash');
        commit('Cloned commit', 'cloned_hash', 'cloned_message');
        commit(
          'Latest commit',
          'latest_hash',
          'latest_message',
          note: cloned.isNotEmpty && latest.isNotEmpty && cloned != latest ? 'Not pulled yet' : null,
        );
        commit('Built commit', 'built_hash', 'built_message');
        when('Last pulled', time('last_pulled_at'));
        when('Last built', time('last_built_at'));
      case ResourceKind.procedure || ResourceKind.action:
        if (item.kind == ResourceKind.procedure) {
          final stages = cfg.objs('stages').length;
          text('Stages', '${stages > 0 ? stages : li.integer('stages')}', mono: true);
        }
        when('Last run', time('last_run_at'));
        when('Next run', item.nextScheduledRun, future: true);
        final schedule = cfg.str('schedule');
        if (schedule.isNotEmpty) {
          final off = cfg.has('schedule_enabled') && !cfg.boolean('schedule_enabled');
          text('Schedule', off ? '$schedule (off)' : schedule, mono: true);
          text('Time zone', cfg.str('schedule_timezone'), mono: true);
        }
        if (cfg.boolean('run_at_startup')) text('At startup', 'Runs when Core starts');
      case ResourceKind.sync:
        repo();
        final paths = cfg.strs('resource_path').isNotEmpty ? cfg.strs('resource_path') : li.strs('resource_path');
        text('Resource path', paths.isNotEmpty ? paths.join('\n') : pick('resource_path'), mono: true);
        if (cfg.boolean('files_on_host')) text('Files', 'On the Core host');
        when('Last synced', time('last_sync_ts'));
        commit('Synced commit', 'last_sync_hash', 'last_sync_message');
        commit('Pending commit', 'pending_hash', 'pending_message');
        if (cfg.has('managed')) {
          text('Managed', cfg.boolean('managed') ? 'Yes, edits in Komodo are written back' : 'No');
        }
        if (cfg.has('delete')) {
          text('Deletes', cfg.boolean('delete') ? 'Resources missing from the files are deleted' : 'Never deletes');
        }
      case ResourceKind.swarm:
        final ids = li.strs('server_ids').isNotEmpty ? li.strs('server_ids') : cfg.strs('server_ids');
        if (ids.isNotEmpty) {
          text('Servers', ids.map(nameOf).join('\n'));
        } else {
          final count = serverCount(li);
          if (count != null) text('Servers', '$count', mono: true);
        }
      case ResourceKind.builder:
        final type = cfg.strOrNull('type') ?? li.str('builder_type');
        text('Type', Fmt.state(type));
        final params = cfg.obj('params');
        text('Server', nameOf(params.strOrNull('server_id')));
        text('Address', params.str('address'), mono: true);
        text('Region', params.str('region'), mono: true);
        text('Instance type', params.strOrNull('instance_type') ?? li.str('instance_type'), mono: true);
        text('Image', params.str('ami_id'), mono: true);
      case ResourceKind.alerter:
        final endpoint = cfg.obj('endpoint').strOrNull('type') ?? li.str('endpoint_type');
        text('Endpoint', Fmt.state(endpoint));
        text('Enabled', li.boolean('enabled', cfg.boolean('enabled', true)) ? 'Yes' : 'No');
        final types = cfg.strs('alert_types');
        text('Alert types', types.isEmpty ? 'All' : types.map(humanizeOperation).join(', '));
      default:
        break;
    }
    rows.add(KeyValueRow('Id', id, mono: true, copyable: true));
    return _RowsPanel(title: 'Details', rows: rows);
  }

  String _registries(J cfg, J li) {
    final raw = cfg['image_registry'];
    final list = raw is List ? jList(raw) : [cfg.obj('image_registry')];
    final out = <String>[];
    for (final r in list) {
      final domain = r.str('domain');
      if (domain.isEmpty) continue;
      final org = r.str('organization');
      out.add(org.isEmpty ? domain : '$domain/$org');
    }
    if (out.isEmpty && li.str('image_registry_domain').isNotEmpty) out.add(li.str('image_registry_domain'));
    return out.join('\n');
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow({required this.label, required this.ts, this.future = false});

  final String label;
  final int ts;
  final bool future;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final words = future ? Fmt.in_(ts) : Fmt.ago(ts);
    return KeyValueRow(
      label,
      words,
      valueWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(words[0].toUpperCase() + words.substring(1), style: context.text.bodyMedium),
          Text(Fmt.dateTime(ts), style: monoStyle(context, size: 11.5, color: p.textMuted)),
        ],
      ),
    );
  }
}

class _CommitRow extends StatelessWidget {
  const _CommitRow({required this.label, required this.hash, required this.message, this.note});

  final String label;
  final String hash;
  final String message;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return KeyValueRow(
      label,
      hash,
      copyable: true,
      valueWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(Fmt.shortId(hash), style: monoStyle(context, size: 12.5)),
          if (message.trim().isNotEmpty)
            Text(message.trim(), style: context.text.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (note != null) Text(note!, style: context.text.labelSmall!.copyWith(color: p.tones.warning)),
        ],
      ),
    );
  }
}

/// The stages of a procedure and the steps in each.
class _Stages extends StatelessWidget {
  const _Stages({required this.config});

  final J config;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final stages = config.objs('stages');
    if (stages.isEmpty) return const SizedBox.shrink();
    return _RowsPanel(
      title: 'Stages',
      rows: [
        for (final (i, s) in stages.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28,
                  child: Text('${i + 1}', style: monoStyle(context, size: 12.5, color: p.textMuted)),
                ),
                Expanded(child: _stage(context, s)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _stage(BuildContext context, J s) {
    final p = context.palette;
    final enabled = s.boolean('enabled', true);
    final steps = s.objs('executions');
    final types = [
      for (final e in steps)
        if (e.boolean('enabled', true)) humanizeOperation(e.obj('execution').str('type')),
    ];
    final name = s.str('name').isEmpty ? 'Stage' : s.str('name');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                name,
                style: context.text.bodyMedium!.copyWith(color: enabled ? p.textPrimary : p.textMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!enabled) ...[const SizedBox(width: Space.x2), const Tag('Off')],
          ],
        ),
        if (types.isNotEmpty)
          Text(types.join(', '), style: context.text.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
      ],
    );
  }
}

/// The last versions a build produced.
class _Versions extends ConsumerWidget {
  const _Versions({required this.buildId});

  final String buildId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final versions = jList(ref.watch(queryProvider(_versionsQuery(buildId))).value);
    if (versions.isEmpty) return const SizedBox.shrink();
    return _RowsPanel(
      title: 'Versions',
      rows: [
        for (final v in versions)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
            child: Row(
              children: [
                Expanded(
                  child: Text('v${versionText(v.obj('version')) ?? '0.0.0'}', style: monoStyle(context, size: 12.5)),
                ),
                Text(Fmt.ago(nonZero(v.intOrNull('ts'))), style: context.text.labelSmall!.copyWith(color: p.textMuted)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Words in a configuration key that mean its value is a secret.
const _secretWords = ['secret', 'token', 'password', 'key', 'credential'];

/// Fields that often carry secrets inside a larger value: environment
/// files, build arguments, whole files and webhook addresses.
const _privateFields = {'environment', 'build_args', 'file_contents', 'url', 'webhook_url'};

bool _isSecret(String key) {
  final k = key.toLowerCase();
  return _privateFields.contains(k) || _secretWords.any(k.contains);
}

/// A copy of [value] with the values of secret keys replaced, at any depth.
Object? _redact(Object? value) {
  if (value is Map) {
    return {
      for (final e in value.entries)
        '${e.key}': _isSecret('${e.key}') && e.value is! bool ? 'hidden' : _redact(e.value),
    };
  }
  if (value is List) return [for (final v in value) _redact(v)];
  return value;
}

bool _isEmpty(Object? v) =>
    v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty) || (v is Map && v.isEmpty);

String _label(String key) {
  final words = key.replaceAll('_', ' ').trim();
  if (words.isEmpty) return key;
  return words[0].toUpperCase() + words.substring(1);
}

/// The configuration as rows, folded away until asked for. Secrets show as
/// hidden, never their value.
class _ConfigSection extends ConsumerStatefulWidget {
  const _ConfigSection({required this.config});

  final J config;

  @override
  ConsumerState<_ConfigSection> createState() => _ConfigSectionState();
}

class _ConfigSectionState extends ConsumerState<_ConfigSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final entries = widget.config.raw.entries.where((e) => !_isEmpty(e.value)).toList();
    if (entries.isEmpty) return const SizedBox.shrink();
    final names = _open ? ref.watch(placeNamesProvider) : const <String, String>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Configuration',
          trailing: TextButton.icon(
            onPressed: () => setState(() => _open = !_open),
            icon: Icon(_open ? Ic.chevronUp : Ic.chevronDown, size: 16),
            label: Text(_open ? 'Hide' : 'Show ${entries.length} fields'),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.x4),
            child: Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (i, e) in entries.indexed) ...[
                    if (i > 0) const Divider(indent: Space.x4),
                    _configRow(context, e.key, e.value, names),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _configRow(BuildContext context, String key, Object? value, Map<String, String> names) {
    final p = context.palette;
    final label = _label(key);
    // A switch like skip_secret_interp holds no secret, so it shows.
    if (_isSecret(key) && value is! bool) {
      return KeyValueRow(
        label,
        'hidden',
        valueWidget: Text('hidden', style: context.text.bodyMedium!.copyWith(color: p.textMuted)),
      );
    }
    if (value is bool) return KeyValueRow(label, value ? 'Yes' : 'No');
    if (value is num) return KeyValueRow(label, '$value', mono: true);
    if (value is String) {
      if (key.endsWith('_id') && names[value] != null) {
        return KeyValueRow(
          label,
          value,
          valueWidget: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(names[value]!, style: context.text.bodyMedium),
              Text(value, style: monoStyle(context, size: 11.5, color: p.textMuted)),
            ],
          ),
        );
      }
      final lines = value.split('\n');
      if (lines.length <= 6 && value.length <= 240) return KeyValueRow(label, value, mono: true);
      return KeyValueRow(
        label,
        value,
        valueWidget: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              lines.take(6).join('\n'),
              style: monoStyle(context, size: 12),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
            ),
            if (lines.length > 6)
              Text('${lines.length - 6} more lines', style: context.text.labelSmall!.copyWith(color: p.textMuted)),
          ],
        ),
      );
    }
    final json = jsonEncode(_redact(value));
    return KeyValueRow(
      label,
      json,
      valueWidget: Text(json, style: monoStyle(context, size: 12), maxLines: 6, overflow: TextOverflow.ellipsis),
    );
  }
}

/// What ran on this resource lately.
class _RecentUpdates extends ConsumerWidget {
  const _RecentUpdates({required this.kind, required this.id});

  final ResourceKind kind;
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final value = ref.watch(queryProvider(_updatesQuery(kind, id)));
    final updates = J.of(value.value).objs('updates').map(UpdateItem.new).take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Recent updates',
          trailing: TextButton(onPressed: () => context.push(Routes.updates), child: const Text('All updates')),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.x4),
          child: Panel(
            padding: EdgeInsets.zero,
            child: updates.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(Space.x4),
                    child: Text(
                      value.isLoading && !value.hasValue
                          ? 'Loading'
                          : 'Nothing has run on this ${kind.singular.toLowerCase()} yet',
                      style: context.text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                  )
                : Column(
                    children: [
                      for (final (i, u) in updates.indexed) ...[
                        if (i > 0) const Divider(indent: Space.x4),
                        UpdateRow(update: u),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
