import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/code_editor.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/file_loader.dart';
import '../../../ui/widgets/forms.dart';
import '../../../ui/widgets/list_tools.dart';
import '../../../ui/widgets/status.dart';
import '../../areas/area_screens.dart' show pickChoicesFrom;
import '../../forms/form_model.dart';
import '../../forms/system_form.dart' show pickChoices;
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import '../../ui/diff_screen.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'app_form.dart' show kubePickers;
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

(String, Tone) _state(String s) => switch (s) {
  'deployed' => ('Deployed', Tone.success),
  'failed' => ('Failed', Tone.danger),
  'superseded' => ('Replaced', Tone.idle),
  'uninstalled' => ('Removed', Tone.idle),
  final p when p.startsWith('pending') || p == 'uninstalling' => ('Working on it', Tone.busy),
  _ => ('Unknown', Tone.idle),
};

/// What Helm installed.
class ReleasesView extends StatelessWidget {
  const ReleasesView({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kube('/helm'),
    each: (ns) => (env.kube('/helm'), {'namespace': ns}),
    what: 'Helm releases',
    nameKey: 'name',
    namespaceKey: 'namespace',
    addLabel: 'Install a chart',
    add: (context) => openPage<void>(context, ChartsScreen(system: system, env: env)),
    row: (context, j) {
      final (words, tone) = _state(j.str('status'));
      return LinkRow(
        Ic.shipWheel,
        j.str('name'),
        () => openPage<void>(
          context,
          ReleaseScreen(system: system, env: env, namespace: j.str('namespace'), name: j.str('name')),
        ),
        subtitle: dots([words, j.str('chart'), if (j.str('appVersion').isNotEmpty) 'app ${j.str('appVersion')}']),
        trailing: 'v${j.str('revision')}',
        tone: tone == Tone.danger ? tone : null,
      );
    },
  );
}

/// One release: what it made, its values and its versions.
class ReleaseScreen extends ConsumerStatefulWidget {
  const ReleaseScreen({
    super.key,
    required this.system,
    required this.env,
    required this.namespace,
    required this.name,
  });

  final String system;
  final Env env;
  final String namespace;
  final String name;

  @override
  ConsumerState<ReleaseScreen> createState() => _ReleaseScreenState();
}

class _ReleaseScreenState extends ConsumerState<ReleaseScreen> {
  /// 0 is the present one.
  int _revision = 0;

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env, ns = widget.namespace, name = widget.name;
    final path = env.kube('/helm/${Uri.encodeComponent(name)}');
    final query = {'namespace': ns, 'showResources': true, if (_revision > 0) 'revision': _revision};
    final value = watchGet(ref, system, path, query);
    final historyQuery = {'namespace': ns};
    final history = [...jList(watchGet(ref, system, '$path/history', historyQuery).value)];
    final latest = history.fold(0, (a, r) => r.integer('version') > a ? r.integer('version') : a);
    final r = J.of(value.value), info = r.obj('info'), meta = r.obj('chart').obj('metadata');
    final (words, tone) = _state(info.str('status'));
    final values = r.obj('values');
    final parts = info.objs('resources');
    final busy = info.str('status').startsWith('pending');
    void show(String title, String text, {bool secret = false}) =>
        openPage<void>(context, _TextScreen(title: title, text: text, secret: secret));
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await kubeAction(
                context,
                system: system,
                env: env,
                id: 'helm-remove:$ns/$name',
                label: 'Remove $name',
                confirm:
                    'Everything that the chart made in ${env.name}, namespace $ns, is deleted, with the history of its '
                    'versions. Volumes that belong to stateful sets usually stay',
                confirmLabel: 'Remove',
                destructive: true,
                typeToConfirm: name,
                done: '$name is removed',
                run: (client) async {
                  await client.send('DELETE', path, query: {'namespace': ns}, timeout: const Duration(minutes: 15));
                  return null;
                },
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, _) => RefreshIndicator(
          onRefresh: () => Future.wait([
            refreshGet(ref, system, path, query),
            refreshGet(ref, system, '$path/history', historyQuery),
          ]),
          child: ListView(
            padding: pagePadding,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: StatusLabel('', text: words, tone: tone),
              ),
              if (tone == Tone.danger && info.str('description').isNotEmpty)
                InlineNotice(
                  info.str('description'),
                  tone: NoticeTone.danger,
                  margin: const EdgeInsets.symmetric(vertical: Space.x3),
                ),
              if (_revision > 0)
                InlineNotice(
                  'This is version $_revision. Version $latest is in use',
                  tone: NoticeTone.info,
                  margin: const EdgeInsets.symmetric(vertical: Space.x3),
                  action: TextButton(onPressed: () => setState(() => _revision = 0), child: const Text('Show it')),
                ),
              const SizedBox(height: Space.x3),
              FactsPanel([
                ('Chart', dots([meta.str('name'), meta.str('version')])),
                ('App version', meta.str('appVersion')),
                ('Namespace', ns),
                ('Version', '${r.integer('version')}'),
                ('Changed', moment(info.str('last_deployed', info.str('lastDeployed')))),
                ('About', meta.str('description')),
              ]),
              const SizedBox(height: Space.x4),
              LinkPanel([
                if (_revision == 0)
                  LinkRow(
                    Ic.pencil,
                    'Change values or version',
                    busy
                        ? null
                        : () => openPage<void>(
                            context,
                            InstallScreen(
                              system: system,
                              env: env,
                              chart: meta.str('name'),
                              repo: r.obj('chartReference').str('repoURL'),
                              version: meta.str('version'),
                              release: name,
                              namespace: ns,
                              values: values.str('userSuppliedValues'),
                            ),
                          ),
                  )
                else
                  LinkRow(Ic.undo2, 'Go back to version $_revision', () => _rollback(_revision)),
                if (history.length > 1)
                  LinkRow(
                    Ic.gitCompare,
                    'Compare with another version',
                    () => _compare(r, [for (final h in history) h.integer('version')]),
                    subtitle: 'Its values and what it makes',
                  ),
                LinkRow(
                  Ic.slidersHorizontal,
                  'Values you set',
                  () => show('Values you set', values.str('userSuppliedValues'), secret: true),
                ),
                LinkRow(
                  Ic.listTree,
                  'All values',
                  () => show('All values', values.str('computedValues'), secret: true),
                ),
                LinkRow(Ic.fileCode, 'Manifest', () => show('Manifest', r.str('manifest'), secret: true)),
                if (info.str('notes').isNotEmpty)
                  LinkRow(Ic.stickyNote, 'Notes', () => show('Notes', info.str('notes'), secret: true)),
                LinkRow(
                  Ic.activity,
                  'Events',
                  () => openPage<void>(
                    context,
                    KubeEventsScreen(
                      system: system,
                      env: env,
                      namespace: ns,
                      title: 'Events of $name',
                      about: {for (final p in parts) p.obj('metadata').str('name')},
                    ),
                  ),
                ),
              ]),
              if (parts.isNotEmpty) ...[
                PageHeader('What it made (${parts.length})'),
                LinkPanel([
                  for (final p in parts)
                    if (p.obj('metadata') case final m)
                      LinkRow(
                        Kind.named(p.str('kind'))?.icon ?? Ic.box,
                        m.str('name'),
                        Kind.named(p.str('kind')) == null
                            ? null
                            : () => openObject(
                                context,
                                system,
                                env,
                                Kind.named(p.str('kind'))!,
                                m.str('namespace', ns),
                                m.str('name'),
                              ),
                        subtitle: dots([
                          Kind.named(p.str('kind'))?.one ?? p.str('kind'),
                          p.obj('status').obj('healthSummary').str('status'),
                          p.obj('status').obj('healthSummary').str('reason'),
                        ]),
                        tone:
                            const {
                              'Unhealthy',
                              'Failed',
                              'Degraded',
                            }.contains(p.obj('status').obj('healthSummary').str('status'))
                            ? Tone.danger
                            : null,
                      ),
                ]),
              ],
              if (history.isNotEmpty) ...[
                const PageHeader('Versions'),
                LinkPanel([
                  for (final h in history..sort((a, b) => b.integer('version').compareTo(a.integer('version'))))
                    LinkRow(
                      Ic.history,
                      'Version ${h.integer('version')}',
                      () => setState(() => _revision = h.integer('version') == latest ? 0 : h.integer('version')),
                      subtitle: dots([
                        _state(h.obj('info').str('status')).$1,
                        dots([
                          h.obj('chart').obj('metadata').str('name'),
                          h.obj('chart').obj('metadata').str('version'),
                        ]),
                        age(h.obj('info').str('last_deployed', h.obj('info').str('lastDeployed'))),
                      ]),
                    ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _compare(J now, List<int> versions) async {
    final mine = now.integer('version');
    final to = await pickChoicesFrom(context, 'Compare version $mine with', {
      for (final v in versions..sort((a, b) => b.compareTo(a)))
        if (v != mine) '$v': 'Version $v',
    });
    if (to == null || !mounted) return;
    final what = await pickChoicesFrom(context, 'What of it?', const {
      'set': 'Values you set',
      'all': 'All values',
      'manifest': 'Manifest',
    });
    if (what == null || !mounted) return;
    String text(J r) => switch (what) {
      'set' => r.obj('values').str('userSuppliedValues'),
      'all' => r.obj('values').str('computedValues'),
      _ => r.str('manifest'),
    };
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final other = J.of(
        await client.get(
          widget.env.kube('/helm/${Uri.encodeComponent(widget.name)}'),
          query: {'namespace': widget.namespace, 'revision': int.parse(to)},
        ),
      );
      if (!mounted) return;
      final older = int.parse(to) < mine;
      await openPage<void>(
        context,
        DiffScreen(
          title: 'Version ${older ? to : mine} to ${older ? mine : to}',
          before: text(older ? other : now),
          after: text(older ? now : other),
          secret: true,
        ),
      );
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<void> _rollback(int revision) async {
    final path = widget.env.kube('/helm/${Uri.encodeComponent(widget.name)}/rollback');
    final ok = await kubeAction(
      context,
      system: widget.system,
      env: widget.env,
      id: 'helm-back:${widget.namespace}/${widget.name}',
      label: 'Take ${widget.name} back to version $revision',
      confirm: 'Its pods in ${widget.env.name} start again with the settings of that version',
      confirmLabel: 'Go back',
      done: '${widget.name} went back to version $revision',
      run: (client) async {
        await client.send(
          'POST',
          path,
          query: {'namespace': widget.namespace, 'revision': revision},
          timeout: const Duration(minutes: 15),
        );
        return null;
      },
    );
    if (ok && mounted) setState(() => _revision = 0);
  }
}

/// A long text to read. One that can hold secrets asks before it shows.
class _TextScreen extends StatefulWidget {
  const _TextScreen({required this.title, required this.text, required this.secret});

  final String title;
  final String text;
  final bool secret;

  @override
  State<_TextScreen> createState() => _TextScreenState();
}

class _TextScreenState extends State<_TextScreen> {
  late final _text = TextEditingController(text: widget.text);
  late bool _open = !widget.secret || widget.text.trim().isEmpty;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: ListView(
      padding: pagePadding,
      children: [
        if (!_open) ...[
          Text('This can hold passwords and keys.', style: context.text.bodyMedium),
          const SizedBox(height: Space.x3),
          FilledButton(onPressed: () => setState(() => _open = true), child: const Text('Show it')),
        ] else if (widget.text.trim().isEmpty)
          const NothingHere('Nothing')
        else
          CodeEditor(inset: false, controller: _text, readOnly: true, semanticLabel: widget.title),
      ],
    ),
  );
}

/// The charts of a repository.
class ChartsScreen extends ConsumerStatefulWidget {
  const ChartsScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  ConsumerState<ChartsScreen> createState() => _ChartsScreenState();
}

/// Portainer sends this as text although it is JSON, and it can be large.
final _chartsProvider = FutureProvider.autoDispose.family<List<J>, (String, String)>((ref, key) async {
  final client = await ref.watch(systemClientProvider(key.$1).future);
  final got = await client.send(
    'GET',
    '/templates/helm',
    query: {'repo': key.$2, 'useCache': true},
    timeout: const Duration(minutes: 5),
  );
  final entries = J.of(got is String ? jsonDecode(got) : got).obj('entries');
  return [
    for (final e in entries.raw.entries)
      if (e.value is List && (e.value as List).isNotEmpty)
        J({
          'name': e.key,
          'versions': [for (final v in e.value as List) J.of(v).str('version')],
          ...J.of((e.value as List).first).raw,
        }),
  ]..sort((a, b) => a.str('name').compareTo(b.str('name')));
}, retry: (_, _) => null);

class _ChartsScreenState extends ConsumerState<ChartsScreen> {
  String? _repo;
  String _filter = '';

  Future<void> _install(Widget screen) async {
    if (await openPage<bool>(context, screen) == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system;
    final me = J.of(watchGet(ref, system, '/users/me').value).integer('Id');
    final own = me == 0 ? const J({}) : J.of(watchGet(ref, system, '/users/$me/helm/repositories').value);
    final repos = {
      if (own.str('GlobalRepository').isNotEmpty) own.str('GlobalRepository'),
      for (final r in own.objs('UserRepositories')) r.str('URL'),
    };
    final repo = _repo ?? repos.firstOrNull;
    final charts = repo == null ? null : ref.watch(_chartsProvider((system, repo)));
    return Scaffold(
      appBar: AppBar(title: const Text('Helm charts')),
      body: ListView(
        padding: pagePadding,
        children: [
          Wrap(
            spacing: Space.x2,
            children: [
              for (final r in repos)
                ChoiceChip(
                  label: Text(Uri.tryParse(r)?.host ?? r),
                  tooltip: r,
                  selected: r == repo,
                  onSelected: (_) => setState(() => _repo = r),
                ),
              ActionChip(
                avatar: const Icon(Ic.plus, size: 16),
                label: const Text('Other repository'),
                onPressed: () async {
                  final url = await askText(
                    context,
                    title: 'Repository',
                    hint: 'https://charts.example.com',
                    help: 'Keep it for later under Manage, Helm repositories',
                    action: 'Open',
                  );
                  if (url != null && url.isNotEmpty && mounted) setState(() => _repo = url);
                },
              ),
            ],
          ),
          if (repo == null) const NothingHere('No repository yet'),
          if (charts != null) ...[
            if (charts.isLoading)
              const Padding(
                padding: EdgeInsets.all(Space.x6),
                child: Column(
                  children: [
                    CircularProgressIndicator(strokeWidth: 1.5),
                    SizedBox(height: Space.x3),
                    Text('Portainer reads the repository. The first time can take a few minutes'),
                  ],
                ),
              )
            else if (charts.hasError)
              SystemError(
                system: system,
                error: charts.error!,
                onRetry: () => ref.invalidate(_chartsProvider((system, repo!))),
              )
            else ...[
              ListFilterField(hint: 'Find a chart', onChanged: (t) => setState(() => _filter = t.toLowerCase())),
              const SizedBox(height: Space.x3),
              if ([
                    for (final c in charts.value!)
                      if (_filter.isEmpty ||
                          c.str('name').contains(_filter) ||
                          c.str('description').toLowerCase().contains(_filter))
                        c,
                  ]
                  case final found)
                found.isEmpty
                    ? const NoMatches()
                    : LinkPanel([
                        for (final c in found.take(100))
                          LinkRow(
                            Ic.package,
                            c.str('name'),
                            () => _install(
                              InstallScreen(
                                system: system,
                                env: widget.env,
                                chart: c.str('name'),
                                repo: repo!,
                                version: c.str('version'),
                                versions: c.strs('versions'),
                                about: c.str('description'),
                              ),
                            ),
                            subtitle: c.str('description'),
                            trailing: c.str('version'),
                          ),
                      ]),
            ],
          ],
        ],
      ),
    );
  }
}

/// Installs a chart, or changes a release of it.
class InstallScreen extends ConsumerStatefulWidget {
  const InstallScreen({
    super.key,
    required this.system,
    required this.env,
    required this.chart,
    required this.repo,
    required this.version,
    this.versions = const [],
    this.about = '',
    this.release = '',
    this.namespace = '',
    this.values = '',
  });

  final String system;
  final Env env;
  final String chart;
  final String repo;
  final String version;
  final List<String> versions;
  final String about;

  /// The release to change, or empty for a new one.
  final String release;
  final String namespace;
  final String values;

  @override
  ConsumerState<InstallScreen> createState() => _InstallScreenState();
}

class _InstallScreenState extends ConsumerState<InstallScreen> {
  late final _name = TextEditingController(text: widget.release.isEmpty ? widget.chart : widget.release);
  late final _ns = TextEditingController(
    text: widget.namespace.isEmpty
        ? ref.read(kubeScopeProvider((widget.system, widget.env.id))).namespace
        : widget.namespace,
  );
  late final _repo = TextEditingController(text: widget.repo);
  late final _values = TextEditingController(text: widget.values);
  late String _version = widget.version;
  late List<String> _versions = widget.versions;
  bool _busy = false, _atomic = true;

  bool get _new => widget.release.isEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.versions.isEmpty && widget.repo.isNotEmpty) unawaited(_readVersions());
  }

  /// The versions to move a release to.
  Future<void> _readVersions() async {
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final got = J.of(await client.get('/templates/helm', query: {'repo': widget.repo, 'chart': widget.chart}));
      final found = [for (final v in got.obj('entries').objs(widget.chart)) v.str('version')];
      if (mounted && found.isNotEmpty) setState(() => _versions = found);
    } on SystemException {
      // A version can still be typed.
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _ns, _repo, _values]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, Object?> _body() => {
    'name': _name.text.trim(),
    'namespace': _ns.text.trim(),
    'chart': widget.chart,
    'repo': _repo.text.trim(),
    'version': _version,
    'values': _values.text,
    if (!_new) 'atomic': _atomic,
  };

  bool _ready() {
    if (_name.text.trim().isEmpty || _ns.text.trim().isEmpty) {
      showMessage(context, 'Give a name and a namespace');
      return false;
    }
    if (_repo.text.trim().isEmpty) {
      showMessage(context, 'Give the repository that the chart is from');
      return false;
    }
    return true;
  }

  Future<void> _preview() async {
    if (!_ready()) return;
    setState(() => _busy = true);
    String? text;
    await kubeAction(
      context,
      system: widget.system,
      env: widget.env,
      id: 'helm-try:${_name.text}',
      label: 'Try ${widget.chart}',
      done: 'Helm accepts it',
      run: (client) async {
        final got = await client.send(
          'POST',
          widget.env.kube('/helm'),
          query: const {'dryRun': true},
          body: _body(),
          timeout: const Duration(minutes: 5),
        );
        text = J.of(got).str('manifest');
        return null;
      },
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (text != null) await openPage<void>(context, _TextScreen(title: 'What it makes', text: text!, secret: true));
  }

  Future<void> _install() async {
    if (!_ready()) return;
    setState(() => _busy = true);
    final name = _name.text.trim();
    final ok = await kubeAction(
      context,
      system: widget.system,
      env: widget.env,
      id: 'helm:${_ns.text}/$name',
      label: _new ? 'Install $name' : 'Change $name',
      confirm: _new
          ? null
          : 'What changed starts again in ${widget.env.name}${_atomic ? '. If it fails, the version before comes back' : ''}',
      confirmLabel: 'Change',
      done: _new ? '$name is installed' : '$name is changed',
      run: (client) async {
        await client.send(
          'POST',
          widget.env.kube('/helm'),
          body: _body(),
          timeout: Duration(minutes: _atomic && !_new ? 31 : 16),
        );
        return null;
      },
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop(true);
  }

  Future<void> _defaults(String kind, String title) async {
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final text = await client.getText(
        '/templates/helm/$kind',
        accept: '*/*',
        query: {'repo': _repo.text.trim(), 'chart': widget.chart, 'version': _version},
      );
      if (!mounted) return;
      if (kind == 'values' && _values.text.trim().isEmpty) {
        setState(() => _values.text = text);
        return;
      }
      await openPage<void>(context, _TextScreen(title: title, text: text, secret: false));
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => UnsavedChangesGuard(
    dirty: _values.text != widget.values && !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(_new ? 'Install ${widget.chart}' : 'Change ${widget.release}')),
      body: ListView(
        padding: pagePadding,
        children: [
          if (widget.about.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x4),
              child: Text(widget.about, style: context.text.bodyMedium),
            ),
          if (_new) ...[
            FormText(controller: _name, label: 'Name', mono: true),
            const SizedBox(height: Space.x3),
            Row(
              children: [
                Expanded(
                  child: FormText(controller: _ns, label: 'Namespace', mono: true),
                ),
                IconButton(
                  tooltip: 'Pick a namespace',
                  icon: const Icon(Ic.folder, size: 20),
                  onPressed: () async {
                    final client = await ref.read(systemClientProvider(widget.system).future);
                    final choices = await kubePickers['kube-namespace']!(
                      PickScope(client: client, place: widget.env.place, values: const {}),
                    );
                    if (!context.mounted) return;
                    final got = (await pickChoices(context, title: 'Namespace', choices: choices))?.firstOrNull;
                    if (got != null && mounted) setState(() => _ns.text = got);
                  },
                ),
              ],
            ),
            const SizedBox(height: Space.x3),
          ],
          FormText(controller: _repo, label: 'Repository', mono: true, hint: 'https://charts.example.com'),
          const SizedBox(height: Space.x3),
          Text('Chart version', style: context.text.labelMedium),
          Wrap(
            spacing: Space.x2,
            children: [
              for (final v in {_version, ..._versions.take(8)})
                if (v.isNotEmpty)
                  ChoiceChip(label: Text(v), selected: v == _version, onSelected: (_) => setState(() => _version = v)),
              ActionChip(
                label: const Text('Other'),
                onPressed: () async {
                  final v = await askText(context, title: 'Chart version', initial: _version);
                  if (v != null && mounted) setState(() => _version = v);
                },
              ),
            ],
          ),
          PageHeader(
            'Values',
            trailing: TextButton(
              onPressed: () => _defaults('values', 'Values of the chart'),
              child: Text(_values.text.trim().isEmpty ? 'Start from the chart’s' : 'See the chart’s'),
            ),
          ),
          FileLoader(inset: false, controller: _values, onChanged: () => setState(() {})),
          const SizedBox(height: Space.x2),
          CodeEditor(
            inset: false,
            controller: _values,
            hint: 'replicaCount: 2',
            onChanged: (_) => setState(() {}),
            semanticLabel: 'Values',
          ),
          const SizedBox(height: Space.x3),
          LinkPanel([
            LinkRow(Ic.bookOpen, 'Read about the chart', () => _defaults('readme', widget.chart)),
            LinkRow(Ic.fileSearch, 'See what it would make', _busy ? null : _preview),
          ]),
          if (!_new) ...[
            const SizedBox(height: Space.x3),
            SwitchesPanel(rows: [SwitchRow('Take it back when it fails', _atomic, (v) => setState(() => _atomic = v))]),
          ],
        ],
      ),
      bottomNavigationBar: EditorBar(
        dirty: true,
        busy: _busy,
        status: _busy ? 'This can take several minutes' : 'Nothing is sent before you press the button',
        primaryLabel: _new ? 'Install' : 'Change',
        onPrimary: _install,
      ),
    ),
  );
}
