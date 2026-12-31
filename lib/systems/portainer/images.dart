import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/files/device_files.dart';
import '../../core/files/tar.dart';
import '../../core/files/text_file.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/file_loader.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart' show pickChoicesFrom;
import '../core/system_client.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/transfer.dart';
import '../ui/work_screen.dart';
import 'container_form.dart';
import 'container_screen.dart' show since;
import 'models.dart';
import 'portainer_api.dart';
import 'portainer_client.dart';

/// Whose login Portainer adds. It wants the standard letters of base64.
Map<String, String> registryHeader(String registry) => {
  if (int.tryParse(registry) case final id? when id > 0)
    'X-Registry-Auth': base64.encode(utf8.encode(jsonEncode({'registryId': id}))),
};

/// Gets [image] onto the machine and says so in [log].
Future<void> pullImage(
  SystemClient client,
  Env env,
  String image, {
  String registry = '',
  Map<String, Object?> at = const {},
  required WorkLog log,
}) async {
  log.say('Getting $image');
  final last = image.split('/').last;
  // Without a tag Docker would get every one there is.
  final name = last.contains(':') || image.contains('@') ? image : '$image:latest';
  await followStream(
    await client.stream(
      'POST',
      env.docker('/images/create'),
      query: {'fromImage': name, ...at},
      headers: registryHeader(registry),
    ),
    log.docker,
  );
}

const _withUse = {'withUsage': true};

/// Every image of an environment, unused ones marked.
class ImagesView extends ConsumerStatefulWidget {
  const ImagesView({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  ConsumerState<ImagesView> createState() => _ImagesViewState();
}

class _ImagesViewState extends ConsumerState<ImagesView> {
  String _filter = '';
  bool _unused = false;

  /// The images ticked to save together, or null when none are being picked.
  Set<String>? _picked;

  String get system => widget.system;
  Env get env => widget.env;
  String get _path => '/docker/${env.id}/images';

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, system, _path, _withUse);
    final access = watchAccess(ref, system);
    final can = access.can('POST', '/endpoints/{env}/docker/images/create');
    return Scaffold(
      floatingActionButton: can && _picked == null ? CreateButton(label: 'Add image', onPressed: _add) : null,
      bottomNavigationBar: _picked == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Space.x3),
                child: Row(
                  children: [
                    TextButton(onPressed: () => setState(() => _picked = null), child: const Text('Cancel')),
                    const Spacer(),
                    FilledButton(
                      onPressed: _picked!.isEmpty ? null : () => _saveAll(jList(value.value)),
                      child: Text('Save ${many(_picked!.length, 'image')}'),
                    ),
                  ],
                ),
              ),
            ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, _path, _withUse),
        builder: (context, data) {
          final all = jList(data)..sort((a, b) => _name(a).toLowerCase().compareTo(_name(b).toLowerCase()));
          final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final shown = [
            for (final j in all)
              if ((!_unused || !j.boolean('used')) &&
                  words.every('${j.strs('tags').join(' ')} ${j.str('id')}'.toLowerCase().contains))
                j,
          ];
          final spare = all.where((j) => !j.boolean('used')).toList();
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, _path, _withUse),
            child: ListView(
              padding: pagePadding,
              children: [
                ListFilterField(hint: 'Name or ID', onChanged: (v) => setState(() => _filter = v)),
                Row(
                  children: [
                    FilterChip(
                      showCheckmark: false,
                      label: Text('Unused ${spare.length}'),
                      selected: _unused,
                      onSelected: (v) => setState(() => _unused = v),
                    ),
                    const Spacer(),
                    if (_picked == null && all.length > 1)
                      TextButton.icon(
                        onPressed: () => setState(() => _picked = {}),
                        icon: const Icon(Ic.download, size: 16),
                        label: const Text('Save several'),
                      ),
                    if (_picked == null && access.can('POST', '/endpoints/{env}/docker/images/prune'))
                      TextButton.icon(
                        onPressed: spare.isEmpty ? null : () => _prune(spare),
                        icon: const Icon(Ic.trash2, size: 16),
                        label: const Text('Clean up'),
                      ),
                  ],
                ),
                const SizedBox(height: Space.x2),
                if (all.isEmpty) const NothingHere('No images'),
                if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
                if (shown.isNotEmpty)
                  LinkPanel([
                    for (final j in shown)
                      LinkRow(
                        _picked == null
                            ? Ic.disc3
                            : _picked!.contains(j.str('id'))
                            ? Ic.squareCheck
                            : Ic.square,
                        _name(j),
                        _picked == null
                            ? () => openPage<void>(context, ImageScreen(system: system, env: env, row: j))
                            : () => setState(() {
                                if (!_picked!.remove(j.str('id'))) _picked!.add(j.str('id'));
                              }),
                        subtitle: dots([
                          Fmt.bytes(j.number('size')),
                          Fmt.ago(j.integer('created') * 1000),
                          j.str('nodeName'),
                          if (!j.boolean('used')) 'unused',
                        ]),
                      ),
                  ]),
              ],
            ),
          );
        },
      ),
    );
  }

  static String _name(J j) {
    final tags = j.strs('tags').where((t) => !t.contains('<none>'));
    return tags.isEmpty ? shortId(j.str('id')) : tags.first;
  }

  /// Puts the ticked images into one file on the phone.
  Future<void> _saveAll(List<J> all) async {
    final of = [
      for (final j in all)
        if (_picked!.contains(j.str('id'))) j,
    ];
    if ({for (final j in of) j.str('nodeName')}.length > 1) {
      return showMessage(context, 'Pick images of one machine: each machine saves its own');
    }
    await downloadTo(
      context,
      system: system,
      path: env.docker('/images/get'),
      name: 'images.tar',
      query: {
        // By their names, so that they have them again after an import.
        'names': [
          for (final j in of)
            ...j.strs('tags').where((t) => !t.contains('<none>')).isEmpty
                ? [j.str('id')]
                : j.strs('tags').where((t) => !t.contains('<none>')),
        ],
        if (of.first.str('nodeName').isNotEmpty) PortainerClient.nodeKey: of.first.str('nodeName'),
      },
    );
    if (mounted) setState(() => _picked = null);
  }

  Future<void> _add() async {
    final how = await pickChoicesFrom(context, 'How?', const {
      'pull': 'Get one from a registry',
      'build': 'Build one from a Dockerfile',
      'remote': 'Build one from a web address',
      'archive': 'Build one from an archive on this phone',
      'load': 'Import a saved image from this phone',
    });
    if (how == null || !mounted) return;
    switch (how) {
      case 'pull':
        await openPage<void>(context, _PullScreen(system: system, env: env));
      case 'build':
        await openPage<void>(context, _BuildScreen(system: system, env: env));
      case 'remote':
        await openPage<void>(context, _RemoteBuild(system: system, env: env));
      default:
        final file = await pickFile(context);
        if (file == null || !mounted) return;
        await openPage<void>(
          context,
          how == 'load'
              ? _LoadScreen(system: system, env: env, file: file)
              : _ArchiveBuild(system: system, env: env, file: file),
        );
    }
  }

  Future<void> _prune(List<J> spare) async {
    final loose = spare.where((j) => j.strs('tags').every((t) => t.contains('<none>'))).length;
    final how = await pickChoicesFrom(context, 'Clean up', {
      if (loose > 0) 'loose': 'Images without a name (${many(loose, 'image')})',
      'all': 'Every image no container uses (${many(spare.length, 'image')})',
      'cache': 'What builds left behind',
    });
    if (how == null || !mounted) return;
    await runCall(
      context,
      system: system,
      verb: 'POST',
      path: env.docker(how == 'cache' ? '/build/prune' : '/images/prune'),
      values: {
        if (how != 'cache')
          'filters': jsonEncode({
            'dangling': [how == 'loose' ? 'true' : 'false'],
          }),
      },
      label: 'Clean up',
      confirm: switch (how) {
        'loose' => 'Images without a name are removed. They are left over from newer versions',
        'all' =>
          'Every image without a container is removed, also ones of stopped stacks. One you need again has to be '
              'pulled or built again',
        _ => 'The next build takes longer, because it starts from nothing',
      },
      confirmLabel: 'Remove',
      destructive: true,
      done: 'Cleaned up',
    );
    if (mounted) await refreshGet(ref, system, _path, _withUse);
  }
}

/// Which machine of a swarm an image goes to.
List<FieldSpec> _nodeField(Env env) => [
  if (env.isSwarm && env.isAgent)
    const FieldSpec('node', label: 'Machine', format: 'docker-node', help: 'Which one of the swarm gets it'),
];

Map<String, Object?> _nodeOf(Map<String, Object?> v) => {
  if ('${v['node'] ?? ''}'.isNotEmpty) PortainerClient.nodeKey: v['node'],
};

/// Brings a saved image from the phone.
class _LoadScreen extends StatelessWidget {
  const _LoadScreen({required this.system, required this.env, required this.file});

  final String system;
  final Env env;
  final PickedFile file;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Import ${file.name}',
    submit: 'Import',
    place: env.place,
    fields: [
      const FieldSpec(
        'name',
        label: 'Give it this name too',
        hint: 'team/app:1.0',
        help: 'Its own names come with the file',
      ),
      ..._nodeField(env),
    ],
    onSubmit: (context, v) => showWork(
      context,
      system: system,
      title: 'Import ${file.name}',
      done: 'Imported',
      run: (client, log) async {
        final at = _nodeOf(v), name = '${v['name'] ?? ''}'.trim();
        String? loaded;
        await followStream(
          await client.sendFile(
            env.docker('/images/load'),
            query: at,
            length: file.size,
            read: file.read,
            sent: (n) =>
                log.put('sent', 'Sent ${Fmt.bytes(n)}${file.size == null ? '' : ' of ${Fmt.bytes(file.size)}'}'),
          ),
          (j) {
            loaded = RegExp(r'^Loaded image(?: ID)?: (\S+)').firstMatch(j.str('stream'))?[1] ?? loaded;
            log.docker(j);
          },
        );
        if (name.isEmpty) return;
        if (loaded == null) throw const ClientException('It is there, but Docker didn’t say which image to name');
        final (repo, tag) = splitTag(name);
        await client.post(env.docker('/images/$loaded/tag'), query: {'repo': repo, 'tag': tag, ...at});
        log.say('Named $repo:$tag');
      },
    ),
  );
}

class _PullScreen extends StatelessWidget {
  const _PullScreen({required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Get an image',
    submit: 'Get',
    place: env.place,
    fields: [
      const FieldSpec('image', label: 'Image', hint: 'nginx:latest', optional: false),
      const FieldSpec('registry', label: 'Registry', format: 'registry', help: 'Whose login to use'),
      ..._nodeField(env),
    ],
    onSubmit: (context, v) => showWork(
      context,
      system: system,
      title: 'Get ${v['image']}',
      done: 'It is there',
      run: (client, log) =>
          pullImage(client, env, '${v['image']}'.trim(), registry: '${v['registry'] ?? ''}', at: _nodeOf(v), log: log),
    ),
  );
}

const _buildFields = [
  FieldSpec('names', label: 'Names', kind: FieldKind.list, hint: 'team/app:1.0', optional: false),
  FieldSpec('dockerfile', label: 'Path of the Dockerfile', fallback: 'Dockerfile'),
];

class _RemoteBuild extends StatelessWidget {
  const _RemoteBuild({required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Build from an address',
    submit: 'Build',
    place: env.place,
    fields: [
      const FieldSpec(
        'remote',
        label: 'Address',
        hint: 'https://github.com/team/app.git#main',
        help: 'A git repository, or an archive to download',
        optional: false,
      ),
      ..._buildFields,
      ..._nodeField(env),
    ],
    onSubmit: (context, v) => showWork(
      context,
      system: system,
      title: 'Build ${(v['names']! as List).first}',
      done: 'Built',
      run: (client, log) async => followStream(
        await client.stream(
          'POST',
          env.docker('/build'),
          query: {'t': v['names'], 'remote': v['remote'], 'dockerfile': v['dockerfile'] ?? 'Dockerfile', ..._nodeOf(v)},
        ),
        log.docker,
      ),
    ),
  );
}

class _ArchiveBuild extends StatelessWidget {
  const _ArchiveBuild({required this.system, required this.env, required this.file});

  final String system;
  final Env env;
  final PickedFile file;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Build from ${file.name}',
    submit: 'Build',
    place: env.place,
    fields: [..._buildFields, ..._nodeField(env)],
    plan: const FormPlan(note: 'A tar archive with the Dockerfile and everything it copies'),
    onSubmit: (context, v) => showWork(
      context,
      system: system,
      title: 'Build ${(v['names']! as List).first}',
      done: 'Built',
      run: (client, log) async => followStream(
        await client.sendFile(
          env.docker('/build'),
          query: {'t': v['names'], 'dockerfile': v['dockerfile'] ?? 'Dockerfile', ..._nodeOf(v)},
          length: file.size,
          read: file.read,
          sent: (n) => log.put('sent', 'Sent ${Fmt.bytes(n)}${file.size == null ? '' : ' of ${Fmt.bytes(file.size)}'}'),
        ),
        log.docker,
      ),
    ),
  );
}

/// Builds from a Dockerfile written here.
class _BuildScreen extends StatefulWidget {
  const _BuildScreen({required this.system, required this.env});

  final String system;
  final Env env;

  @override
  State<_BuildScreen> createState() => _BuildScreenState();
}

class _BuildScreenState extends State<_BuildScreen> {
  final _name = TextEditingController(), _file = TextEditingController();
  final _more = <String, List<int>>{};
  Object? _node;

  /// Files a COPY needs, sent with the Dockerfile.
  Future<void> _addFile() async {
    final file = await pickFile(context);
    if (file == null || !mounted) return;
    final bytes = <int>[];
    try {
      await for (final part in file.read()) {
        bytes.addAll(part);
        if (bytes.length > _most) break;
      }
    } on TextFileException catch (e) {
      if (mounted) showMessage(context, e.message);
      return;
    }
    if (!mounted) return;
    if (bytes.length + _more.values.fold(0, (n, b) => n + b.length) > _most) {
      return showMessage(context, 'That is over ${Fmt.bytes(_most)}. Build from an archive for larger files');
    }
    setState(() => _more[file.name] = bytes);
  }

  static const _most = 32 * 1024 * 1024;

  Future<void> _pickNode() async {
    try {
      final client = await ProviderScope.containerOf(
        context,
        listen: false,
      ).read(systemClientProvider(widget.system).future);
      final all = [
        for (final n in jList(await client.get(widget.env.docker('/nodes')))) n.obj('Description').str('Hostname'),
      ];
      if (!mounted) return;
      final node = await pickChoicesFrom(context, 'Which machine builds it?', {for (final n in all) n: n});
      if (node != null && mounted) setState(() => _node = node);
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _file.dispose();
    super.dispose();
  }

  Future<void> _build() async {
    final names = [
      for (final n in _name.text.split(RegExp('[, ]+')))
        if (n.isNotEmpty) n,
    ];
    if (names.isEmpty) return showMessage(context, 'Give the image a name');
    final ok = await showWork(
      context,
      system: widget.system,
      title: 'Build ${names.first}',
      done: 'Built',
      run: (client, log) async {
        final query = {'t': names, PortainerClient.nodeKey: ?_node};
        final to = widget.env.docker('/build');
        if (_more.isEmpty) {
          return followStream(await client.stream('POST', to, query: query, body: {'content': _file.text}), log.docker);
        }
        final archive = tarOf({'Dockerfile': utf8.encode(_file.text), ..._more});
        await followStream(
          await client.sendFile(to, query: query, length: archive.length, read: () => Stream.value(archive)),
          log.docker,
        );
      },
    );
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => UnsavedChangesGuard(
    dirty: _file.text.isNotEmpty,
    child: Scaffold(
      appBar: AppBar(title: const Text('Build an image')),
      body: ListView(
        padding: pagePadding,
        children: [
          FormText(controller: _name, label: 'Name', hint: 'team/app:1.0', mono: true),
          const SizedBox(height: Space.x4),
          FileLoader(inset: false, controller: _file, onChanged: () => setState(() {})),
          const SizedBox(height: Space.x2),
          CodeEditor(
            inset: false,
            controller: _file,
            hint: 'FROM alpine\nRUN apk add --no-cache curl',
            onChanged: (_) => setState(() {}),
            semanticLabel: 'Dockerfile',
          ),
          const SizedBox(height: Space.x4),
          LinkPanel([
            for (final f in _more.entries)
              LinkRow(
                Ic.file,
                f.key,
                () => setState(() => _more.remove(f.key)),
                subtitle: 'Tap to leave it out',
                trailing: Fmt.bytes(f.value.length),
              ),
            LinkRow(Ic.plus, 'Add a file', _addFile, subtitle: 'What a COPY in it needs'),
            if (widget.env.isSwarm && widget.env.isAgent)
              LinkRow(Ic.server, 'Machine', _pickNode, trailing: '${_node ?? 'Any'}'),
          ]),
        ],
      ),
      bottomNavigationBar: EditorBar(
        dirty: true,
        busy: false,
        status: 'Nothing is sent before you press Build',
        primaryLabel: 'Build',
        onPrimary: _file.text.trim().isEmpty ? null : _build,
      ),
    ),
  );
}

/// One image: its names, how it was made and what it brings.
class ImageScreen extends ConsumerWidget {
  const ImageScreen({super.key, required this.system, required this.env, required this.row});

  final String system;
  final Env env;

  /// What the list said.
  final J row;

  Map<String, Object?> get _at => {if (row.str('nodeName').isNotEmpty) PortainerClient.nodeKey: row.str('nodeName')};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = row.str('id'), path = env.docker('/images/$id/json');
    final value = watchGet(ref, system, path, _at);
    final history = jList(watchGet(ref, system, env.docker('/images/$id/history'), _at).value);
    final engine = J.of(watchGet(ref, system, env.docker('/info')).value);
    final access = watchAccess(ref, system);
    final can = access.can('DELETE', '/endpoints/{env}/docker/images/{name}');
    final j = J.of(value.value), c = j.obj('Config');
    final tags = value.hasValue ? j.strs('RepoTags') : row.strs('tags');
    final title = tags.isEmpty ? shortId(id) : tags.first;
    Future<void> refresh() => refreshGet(ref, system, path, _at);
    return Scaffold(
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          if (can)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () => _remove(context, title, tags),
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, _) => RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            padding: pagePadding,
            children: [
              Wrap(
                spacing: Space.x2,
                runSpacing: Space.x2,
                children: [
                  FilledButton.icon(
                    onPressed: () => openPage<void>(
                      context,
                      ContainerFormScreen(
                        system: system,
                        env: env,
                        info: engine,
                        preset: {
                          'image': tags.isEmpty ? id : tags.first,
                          'pull': false,
                          if (row.str('nodeName').isNotEmpty) 'node': row.str('nodeName'),
                        },
                      ),
                    ),
                    icon: const Icon(Ic.play, size: 16),
                    label: const Text('Run it'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _tag(context, id),
                    icon: const Icon(Ic.tag, size: 16),
                    label: const Text('Add a name'),
                  ),
                  if (tags.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => downloadTo(
                        context,
                        system: system,
                        path: env.docker('/images/get'),
                        name: '${tags.first.replaceAll(RegExp('[^A-Za-z0-9.-]+'), '-')}.tar',
                        query: {'names': tags, ..._at},
                      ),
                      icon: const Icon(Ic.download, size: 16),
                      label: const Text('Save to phone'),
                    ),
                ],
              ),
              const PageHeader('Names'),
              if (tags.isEmpty)
                Panel(child: Text('It has none', style: context.text.bodySmall))
              else
                LinkPanel([for (final t in tags) LinkRow(Ic.tag, t, can ? () => _onTag(context, t) : null)]),
              const PageHeader('Details'),
              FactsPanel(
                [
                  ('ID', id),
                  ('Size', Fmt.bytes(j.number('Size'))),
                  ('Made', since(j.str('Created'))),
                  ('For', dots([j.str('Os'), j.str('Architecture'), j.str('Variant')])),
                  ('Made by', j.str('Author')),
                  ('Used', row.boolean('used') ? 'Yes' : 'By no container'),
                  ('Command', [...c.strs('Entrypoint'), ...c.strs('Cmd')].join(' ')),
                  ('User', c.str('User')),
                  ('Works in', c.str('WorkingDir')),
                  ('Ports', c.obj('ExposedPorts').raw.keys.join(', ')),
                  ('Volumes', c.obj('Volumes').raw.keys.join(', ')),
                ],
                mono: const {'ID'},
              ),
              if (c.strs('Env').isNotEmpty) ...[
                const PageHeader('Variables'),
                PairsPanel(readPairs(c.strs('Env').join('\n'))),
              ],
              if (c.strMap('Labels').isNotEmpty) ...[
                const PageHeader('Labels'),
                PairsPanel(c.strMap('Labels'), hide: false),
              ],
              if (history.isNotEmpty) ...[
                PageHeader('Layers (${history.length})'),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, h) in history.indexed) ...[
                        if (i > 0) const Divider(indent: Space.x4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                h.str('CreatedBy').replaceFirst(RegExp(r'^/bin/sh -c (#\(nop\) +)?'), ''),
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: monoStyle(context, size: 12),
                              ),
                              if (h.number('Size') > 0)
                                Text(Fmt.bytes(h.number('Size')), style: context.text.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: Space.x4),
              LinkPanel([
                LinkRow(
                  Ic.braces,
                  'Inspect',
                  () => openPage<void>(context, JsonScreen(system: system, title: title, path: path, query: _at)),
                  subtitle: 'Everything Docker knows about it',
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, String title, List<String> tags) async {
    final used = row.boolean('used');
    final ok = await runCall(
      context,
      system: system,
      verb: 'DELETE',
      path: env.docker('/images/${row.str('id')}'),
      values: {if (used || tags.length > 1) 'force': true, ..._at},
      label: 'Remove $title',
      confirm: used
          ? 'A container still uses this image. Its names are taken away and it is removed as far as Docker allows. '
                'The container keeps running, but can’t be made again without the image'
          : tags.length > 1
          ? 'All ${tags.length} names and the image are removed'
          : 'The image is removed. If you need it again, it has to be pulled or built again',
      confirmLabel: 'Remove',
      destructive: true,
      done: '$title removed',
    );
    if (ok && context.mounted) Navigator.of(context).pop();
  }

  Future<void> _tag(BuildContext context, String id) async {
    final name = await askText(context, title: 'Add a name', hint: 'example.com/team/app:1.0', action: 'Add');
    if (name == null || name.isEmpty || !context.mounted) return;
    final (repo, tag) = splitTag(name);
    await runCall(
      context,
      system: system,
      verb: 'POST',
      path: env.docker('/images/$id/tag'),
      values: {'repo': repo, 'tag': tag, ..._at},
      label: 'Add a name',
      done: 'Named $repo:$tag',
    );
  }

  Future<void> _onTag(BuildContext context, String tag) async {
    final what = await pickChoicesFrom(context, tag, const {
      'push': 'Send it to its registry',
      'pull': 'Get the newest version',
      'untag': 'Take this name away',
    });
    if (what == null || !context.mounted) return;
    if (what == 'untag') {
      await runCall(
        context,
        system: system,
        verb: 'DELETE',
        path: env.docker('/images/$tag'),
        values: _at,
        label: 'Take $tag away',
        confirm: 'If this is its last name and nothing uses the image, the image goes too',
        confirmLabel: 'Take away',
        destructive: true,
        done: '$tag is gone',
      );
      return;
    }
    await openPage<void>(
      context,
      FieldsFormScreen(
        system: system,
        title: what == 'push' ? 'Send $tag' : 'Get $tag',
        submit: what == 'push' ? 'Send' : 'Get',
        place: env.place,
        fields: const [FieldSpec('registry', label: 'Registry', format: 'registry', help: 'Whose login to use')],
        onSubmit: (context, v) => showWork(
          context,
          system: system,
          title: what == 'push' ? 'Send $tag' : 'Get $tag',
          done: what == 'push' ? 'Sent' : 'It is there',
          run: (client, log) async {
            final registry = '${v['registry'] ?? ''}';
            if (what == 'pull') return pullImage(client, env, tag, registry: registry, at: _at, log: log);
            final (repo, name) = splitTag(tag);
            return followStream(
              await client.stream(
                'POST',
                env.docker('/images/$repo/push'),
                query: {'tag': name, ..._at},
                // Docker wants the header even without a login.
                headers: {'X-Registry-Auth': 'e30=', ...registryHeader(registry)},
              ),
              log.docker,
            );
          },
        ),
      ),
    );
  }
}

/// `host:5000/team/app:1.0` as the name and the tag.
(String, String) splitTag(String name) {
  final slash = name.lastIndexOf('/'), colon = name.lastIndexOf(':');
  return colon > slash ? (name.substring(0, colon), name.substring(colon + 1)) : (name, 'latest');
}
