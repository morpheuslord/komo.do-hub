import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../state/data.dart' show foregroundProvider;
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'proxmox_client.dart';
import 'words.dart';

/// The journal of a node, live, whole or of one service.
class JournalScreen extends ConsumerStatefulWidget {
  const JournalScreen({super.key, required this.system, required this.node, this.unit});

  final String system;
  final String node;
  final String? unit;

  @override
  ConsumerState<JournalScreen> createState() => _JournalScreenState();
}

class _JournalScreenState extends ConsumerState<JournalScreen> {
  final _lines = <String>[];
  final _scroll = ScrollController();
  String? _cursor;
  String _filter = '';
  bool _follow = true;
  bool _busy = false;
  Object? _error;
  Timer? _timer;

  /// What to ask for, by its name in the menu. 4 is a warning, 3 an error, and
  /// a level counts everything worse with it.
  static const _kinds = <String, Map<String, Object?>>{
    'Everything': {},
    'Warnings and worse': {'priority': '4'},
    'Errors only': {'priority': '3'},
    'From the kernel': {'kernel': 1},
  };
  String _kind = 'Everything';

  /// Older versions can't filter.
  bool _knows(String field) =>
      ref.read(apiSchemaProvider(widget.system)).value?.method('GET', '/nodes/{node}/journal')?.field(field) != null;

  void _show(String kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _lines.clear();
      _cursor = null;
      _error = null;
    });
    _busy = false;
    unawaited(_load());
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_follow && ref.read(foregroundProvider)) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    final kind = _kind;
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final got = await client.get(
        '/nodes/${widget.node}/journal',
        query: {
          if (_cursor == null) 'lastentries': 500 else 'startcursor': _cursor,
          if (widget.unit != null) (_knows('unit') ? 'unit' : 'service'): widget.unit,
          ..._kinds[_kind]!,
        },
      );
      if (!mounted || kind != _kind) return;
      // The first and the last line are bookmarks, not text.
      final rows = [for (final l in got is List ? got : const []) '$l'];
      setState(() {
        _error = null;
        if (rows.length > 1) {
          final fresh = rows.sublist(1, rows.length - 1);
          final again = _cursor != null && fresh.isNotEmpty && _lines.isNotEmpty && fresh.first == _lines.last;
          _lines.addAll(again ? fresh.skip(1) : fresh);
          if (_lines.length > 5000) _lines.removeRange(0, _lines.length - 5000);
        }
        if (rows.isNotEmpty) _cursor = rows.last;
      });
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final shown = _filter.isEmpty
        ? _lines
        : [
            for (final l in _lines)
              if (l.toLowerCase().contains(_filter)) l,
          ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.unit ?? 'System log'),
        actions: [
          if (_knows('priority'))
            PopupMenuButton<String>(
              tooltip: 'What to show',
              icon: Icon(_kind == 'Everything' ? Ic.listFilter : Ic.listChecks, size: 20),
              onSelected: _show,
              itemBuilder: (_) => [
                for (final k in _kinds.keys) CheckedPopupMenuItem(value: k, checked: k == _kind, child: Text(k)),
              ],
            ),
          IconButton(
            tooltip: _follow ? 'Stop following' : 'Follow',
            isSelected: _follow,
            icon: Icon(_follow ? Ic.pause : Ic.play, size: 20),
            onPressed: () => setState(() => _follow = !_follow),
          ),
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Ic.copy, size: 20),
            onPressed: shown.isEmpty ? null : () => copyToClipboard(context, shown.join('\n'), what: 'Log'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListFilterField(hint: 'Search the log', onChanged: (v) => setState(() => _filter = v.toLowerCase().trim())),
          if (_error != null && _lines.isNotEmpty) InlineNotice(describeError(_error!).$2),
          Expanded(
            child: _error != null && _lines.isEmpty
                ? SystemError(system: widget.system, error: _error!, onRetry: _load)
                : shown.isEmpty
                ? (_cursor == null
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
                      : const EmptyState(icon: Ic.scrollText, title: 'Nothing in the log'))
                : SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x8),
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final l = shown[shown.length - 1 - i];
                        final bad = RegExp('error|fail|critical|panic', caseSensitive: false).hasMatch(l);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1),
                          child: Text(l, style: monoStyle(context, size: 11.5, color: bad ? p.tones.danger : null)),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// The network cards, bridges and bonds of a node. Changes wait until they
/// are applied, and show here first.
class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key, required this.system, required this.area, required this.place});

  final String system;
  final Area area;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = fillPath(area.path, place);
    // Read again with the list, whose answer it comes with.
    watchGet(ref, system, path);
    final changes = ref.watch(_changesProvider((system, path))).value ?? '';
    return Scaffold(
      appBar: AppBar(title: Text(area.title)),
      floatingActionButton: AreaCreateButton(system: system, area: area, place: place),
      body: Column(
        children: [
          if (changes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const StatusLabel('', text: 'Changes wait to be applied', tone: Tone.warning),
                    const SizedBox(height: Space.x2),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(child: Text(changes, style: monoStyle(context, size: 11))),
                    ),
                    const SizedBox(height: Space.x3),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => _step(
                              context,
                              ref,
                              path,
                              'DELETE',
                              'Drop the changes',
                              'Every change that waits is forgotten',
                            ),
                            child: const Text('Drop'),
                          ),
                        ),
                        const SizedBox(width: Space.x2),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => _step(
                              context,
                              ref,
                              path,
                              'PUT',
                              'Apply the changes',
                              'The network is loaded again now. A mistake can cut you off from this node, and then only its '
                                  'own screen and keyboard help',
                            ),
                            child: const Text('Apply'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: AreaList(system: system, area: area, place: place),
          ),
        ],
      ),
    );
  }

  Future<void> _step(BuildContext context, WidgetRef ref, String path, String verb, String label, String text) async {
    await runCall(context, system: system, verb: verb, path: path, label: label, confirm: text, destructive: true);
    ref.invalidate(_changesProvider((system, path)));
  }
}

final _changesProvider = FutureProvider.autoDispose.family<String, (String, String)>((ref, at) async {
  final (system, path) = at;
  final client = await ref.watch(systemClientProvider(system).future) as ProxmoxClient;
  return J.of(await client.envelope(path)).str('changes');
}, retry: (_, _) => null);

/// Where a node gets its packages from.
class RepositoriesScreen extends ConsumerWidget {
  const RepositoriesScreen({super.key, required this.system, required this.node});
  final String system;
  final String node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/nodes/$node/apt/repositories';
    final access = watchAccess(ref, system);
    final canEdit = access.can('POST', '/nodes/{node}/apt/repositories', {'node': node});
    return Scaffold(
      appBar: AppBar(title: const Text('Repositories')),
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, path),
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final j = J.of(data);
          final digest = j['digest'];
          final standard = j.objs('standard-repos');
          return ListView(
            padding: pagePadding,
            children: [
              for (final e in j.objs('errors'))
                InlineNotice(
                  '${e.str('path')}: ${e.str('error')}',
                  tone: NoticeTone.danger,
                  margin: const EdgeInsets.only(bottom: Space.x2),
                ),
              for (final i in j.objs('infos'))
                if (i.str('kind') == 'warning')
                  InlineNotice(i.str('message'), margin: const EdgeInsets.only(bottom: Space.x2)),
              if (standard.any((s) => !s.has('status'))) ...[
                const PageHeader('Known repositories to add'),
                LinkPanel([
                  for (final s in standard)
                    if (!s.has('status'))
                      LinkRow(
                        Ic.plus,
                        s.str('name'),
                        !canEdit
                            ? null
                            : () => runCall(
                                context,
                                system: system,
                                verb: 'PUT',
                                path: path,
                                label: 'Add ${s.str('name')}',
                                confirm: s.str('description'),
                                values: {'handle': s.str('handle'), 'digest': digest},
                                done: 'Added',
                              ),
                        subtitle: s.str('description').split('\n').first,
                      ),
                ]),
              ],
              for (final f in j.objs('files')) ...[
                PageHeader(f.str('path').split('/').last),
                for (final (i, r) in f.objs('repositories').indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: Panel(
                      padding: const EdgeInsets.only(left: Space.x4, top: Space.x2, bottom: Space.x2, right: Space.x2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.strs('URIs').join(' '), style: monoStyle(context, size: 12)),
                                Text(
                                  dots([
                                    r.strs('Suites').join(' '),
                                    r.strs('Components').join(' '),
                                    r.str('Comment').trim(),
                                  ]),
                                  style: context.text.labelSmall!.copyWith(color: context.palette.textMuted),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: flag(r, 'Enabled'),
                            onChanged: !canEdit
                                ? null
                                : (on) => runCall(
                                    context,
                                    system: system,
                                    verb: 'POST',
                                    path: path,
                                    label: on ? 'Turn repository on' : 'Turn repository off',
                                    values: {'path': f.str('path'), 'index': i, 'enabled': on, 'digest': digest},
                                    done: on ? 'Turned on' : 'Turned off',
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A long text a node writes on request, like its report or a changelog.
class ServerTextScreen extends ConsumerWidget {
  const ServerTextScreen({
    super.key,
    required this.system,
    required this.path,
    required this.title,
    this.query = const {},
    this.warn,
    this.read,
  });

  final String system;
  final String path;
  final String title;
  final Map<String, Object?> query;

  /// Said above it.
  final String? warn;
  final String Function(Object? data)? read;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(
      serverTextProvider((system, path, query.entries.map((e) => '${e.key}=${e.value}').join('&'))),
    );
    String text(Object? d) =>
        read?.call(d) ??
        (d is String
            ? d
            : d is List
            ? d.map((l) => l is Map ? '${l['t'] ?? l['line'] ?? l}' : '$l').join('\n')
            : '${d ?? ''}');
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Ic.copy, size: 20),
            onPressed: value.hasValue ? () => copyToClipboard(context, text(value.value), what: title) : null,
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        loading: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
        onRetry: () => ref.invalidate(serverTextProvider),
        builder: (context, data) {
          final lines = text(data).split('\n');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (warn != null) InlineNotice(warn!),
              Expanded(
                child: SelectionArea(
                  child: ListView.builder(
                    padding: pagePadding,
                    itemCount: lines.length,
                    itemBuilder: (context, i) =>
                        Text(lines[i].isEmpty ? ' ' : lines[i], style: monoStyle(context, size: 11.5)),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Read once, with more time than usual, and not again by itself.
final serverTextProvider = FutureProvider.autoDispose.family<dynamic, (String, String, String)>((ref, at) async {
  final (system, path, query) = at;
  final client = await ref.watch(systemClientProvider(system).future);
  return client.send('GET', path, query: Uri.splitQueryString(query), timeout: const Duration(seconds: 120));
}, retry: (_, _) => null);
