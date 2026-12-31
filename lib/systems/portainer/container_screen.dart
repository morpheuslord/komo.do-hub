import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../features/logs/log_screen.dart';
import '../../state/data.dart' show foregroundProvider;
import '../../ui/drawings/containers.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/charts.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/whereabouts.dart';
import 'access.dart';
import 'console.dart';
import 'container_form.dart';
import 'containers.dart';
import 'docker_screen.dart' show allContainers;
import 'logs.dart';
import 'models.dart';
import 'stacks.dart';

Future<void> openContainer(BuildContext context, String system, Env env, Box box) =>
    openPage<void>(context, ContainerScreen(system: system, env: env, first: box));

/// One container: what it does now, what it is wired to and every step on
/// it. It is found by its name, because editing one makes a new one.
class ContainerScreen extends ConsumerStatefulWidget {
  const ContainerScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final Box first;

  @override
  ConsumerState<ContainerScreen> createState() => _ContainerScreenState();
}

class _ContainerScreenState extends ConsumerState<ContainerScreen> {
  late String _name = widget.first.name;
  final _samples = <J>[];
  BoxUse? _use;
  Timer? _timer;
  bool _reading = false;
  List<J> _all = const [];

  String get system => widget.system;
  Env get env => widget.env;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _measure());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Docker keeps no history, so the charts grow while this is open.
  Future<void> _measure() async {
    if (_reading || !mounted || !ref.read(foregroundProvider)) return;
    final box = _find(_all);
    if (!box.running) return;
    _reading = true;
    try {
      final client = await ref.read(systemClientProvider(system).future);
      final got = BoxUse.of(
        J.of(await client.get(env.docker('/containers/${box.id}/stats'), query: {'stream': false, ...box.at})),
      );
      if (got == null || !mounted) return;
      final before = _use, now = DateTime.now();
      final last = _samples.isEmpty ? null : _samples.last;
      final seconds = last == null ? 0.0 : (now.millisecondsSinceEpoch / 1000 - last.number('time'));
      double rate(double Function(BoxUse u) f) =>
          before == null || seconds <= 0 ? 0 : ((f(got) - f(before)) / seconds).clamp(0, double.infinity).toDouble();
      setState(() {
        _use = got;
        _samples.add(
          J({
            'time': now.millisecondsSinceEpoch / 1000,
            'cpu': got.cpu,
            'memory': got.memoryPercent,
            if (before != null) ...{
              'rx': rate((u) => u.rx),
              'tx': rate((u) => u.tx),
              'read': rate((u) => u.read),
              'write': rate((u) => u.write),
            },
          }),
        );
        if (_samples.length > 200) _samples.removeAt(0);
      });
    } on SystemException {
      // The state above says when it can't be reached.
    } finally {
      _reading = false;
    }
  }

  Box _find(List<J> all) {
    for (final j in all) {
      final b = Box(j);
      if (b.name == _name && b.node == widget.first.node) return b;
    }
    return widget.first;
  }

  @override
  Widget build(BuildContext context) {
    final path = env.docker('/containers/json');
    final list = watchGet(ref, system, path, allContainers);
    final all = _all = jList(list.value);
    final engine = J.of(watchGet(ref, system, env.docker('/info')).value);
    final box = _find(all);
    final gone = list.hasValue && !all.any((j) => Box(j).name == _name);
    final inspectPath = env.docker('/containers/${box.id}/json');
    final inspect = J.of(watchGet(ref, system, inspectPath, box.at).value);
    final access = watchAccess(ref, system);
    bool can(String verb, String p) =>
        !box.isPortainer && access.can(verb, '/endpoints/{env}/docker/containers/{id}$p');
    final (words, tone) = box.state;
    final mounts = inspect.objs('Mounts');
    final config = inspect.obj('Config'), host = inspect.obj('HostConfig'), state = inspect.obj('State');
    final networks = inspect.obj('NetworkSettings').obj('Networks');
    final use = box.running ? _use : null;
    final health = state.obj('Health');
    Future<void> refresh() =>
        Future.wait([refreshGet(ref, system, path, allContainers), refreshGet(ref, system, inspectPath, box.at)]);
    return Scaffold(
      appBar: AppBar(
        title: Text(_name, overflow: TextOverflow.ellipsis),
        actions: [
          if (can('POST', '/start') && !gone)
            PopupMenuButton<VoidCallback>(
              icon: const Icon(Ic.ellipsisVertical, size: 20),
              tooltip: 'More steps',
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                for (final s in BoxStep.values)
                  if (s.fits(box)) PopupMenuItem(value: () => _step(s, box), child: Text(s.label)),
                PopupMenuItem(value: () => _rename(box), child: const Text('Rename')),
                // Portainer can't do this one on Podman.
                if (!env.isPodman) PopupMenuItem(value: () => _recreate(box, inspect), child: const Text('Recreate')),
                PopupMenuItem(value: () => _commit(box), child: const Text('Save as an image')),
              ],
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: list,
        onRetry: refresh,
        builder: (context, _) {
          if (gone) {
            return const EmptyState(
              icon: Ic.container,
              title: 'Not there any more',
              message: 'It was removed, or made again under another name',
            );
          }
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: pagePadding,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusLabel('', text: words, tone: tone),
                ),
                Text(
                  dots([box.image, box.stack, box.node, box.j.str('Status')]),
                  style: context.text.bodySmall!.copyWith(color: context.palette.textSecondary),
                ),
                Center(
                  child: DrawingView(
                    DeploymentDrawing(
                      name: _name,
                      look: box.look,
                      cpu: use?.cpu.clamp(0, 100).toDouble(),
                      memory: use?.memoryPercent,
                      ports: box.ports.length,
                      volumes: mounts.length,
                    ),
                    maxHeight: 220,
                  ),
                ),
                if (box.isPortainer)
                  const InlineNotice(
                    'This is Portainer itself. Stopping or changing it from here would cut the app off',
                    margin: EdgeInsets.only(bottom: Space.x3),
                  ),
                if (state.str('Error').isNotEmpty)
                  InlineNotice(
                    state.str('Error'),
                    tone: NoticeTone.danger,
                    margin: const EdgeInsets.only(bottom: Space.x3),
                  ),
                Wrap(
                  spacing: Space.x2,
                  runSpacing: Space.x2,
                  children: [
                    if (can('POST', '/start'))
                      for (final s in [BoxStep.start, BoxStep.unpause, BoxStep.restart, BoxStep.stop])
                        if (s.fits(box))
                          s == BoxStep.start
                              ? FilledButton.icon(
                                  onPressed: () => _step(s, box),
                                  icon: Icon(s.icon, size: 16),
                                  label: Text(s.label),
                                )
                              : OutlinedButton.icon(
                                  onPressed: () => _step(s, box),
                                  icon: Icon(s.icon, size: 16),
                                  label: Text(s.label),
                                ),
                    if (can('POST', '/exec') && box.running)
                      GestureDetector(
                        onLongPress: () => openConsole(context, system, env, box, ask: true),
                        child: OutlinedButton.icon(
                          onPressed: () => openConsole(context, system, env, box),
                          icon: const Icon(Ic.squareTerminal, size: 16),
                          label: const Text('Terminal'),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => openPage<void>(
                        context,
                        LogScreen(
                          source: DockerLog(
                            system: system,
                            path: env.docker('/containers/${box.id}/logs'),
                            title: _name,
                            query: box.at,
                            tty: config.raw.isEmpty ? null : config.boolean('Tty'),
                          ),
                        ),
                      ),
                      icon: const Icon(Ic.scrollText, size: 16),
                      label: const Text('Logs'),
                    ),
                  ],
                ),
                if (use != null) ...[
                  const PageHeader('Now'),
                  _Use(use: use, cores: engine.integer('NCPU', 1)),
                  for (final c in _charts)
                    if (chartPanel(context, c, _samples) case final w?)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.x2),
                        child: w,
                      ),
                ],
                const SizedBox(height: Space.x4),
                LinkPanel([
                  if (can('POST', '/exec') && box.running) ...[
                    LinkRow(
                      Ic.squareTerminal,
                      'Run a command',
                      () => openConsole(context, system, env, box, ask: true),
                      subtitle: 'Choose the shell or command, and the user',
                    ),
                    LinkRow(
                      Ic.plug,
                      'Attach',
                      () => openAttached(context, system, env, box),
                      subtitle: 'Talk to the program it runs',
                    ),
                  ],
                  if (box.running)
                    LinkRow(
                      Ic.listTree,
                      'Processes',
                      () => openPage<void>(context, ProcessesScreen(system: system, env: env, box: box)),
                    ),
                  if (can('POST', '/update')) ...[
                    LinkRow(
                      Ic.pencil,
                      'Edit',
                      inspect.raw.isEmpty
                          ? null
                          : () => openPage<void>(
                              context,
                              ContainerFormScreen(
                                system: system,
                                env: env,
                                info: engine,
                                from: box,
                                inspect: inspect,
                                onName: (n) => mounted ? setState(() => _name = n) : null,
                              ),
                            ),
                      subtitle: 'Every setting. The container is made again with them',
                    ),
                    LinkRow(
                      Ic.copyPlus,
                      'Duplicate',
                      inspect.raw.isEmpty
                          ? null
                          : () => openPage<void>(
                              context,
                              ContainerFormScreen(
                                system: system,
                                env: env,
                                info: engine,
                                from: box,
                                inspect: inspect,
                                duplicate: true,
                              ),
                            ),
                    ),
                    LinkRow(
                      Ic.gauge,
                      'Limits',
                      () => _limits(box, host),
                      subtitle: 'CPU and memory, changed while it runs',
                      trailing: dots([
                        if (host.number('NanoCpus') > 0) '${_trim(host.number('NanoCpus') / 1e9)} CPU',
                        if (host.number('Memory') > 0) Fmt.bytes(host.number('Memory')),
                      ]).orDash,
                    ),
                    LinkRow(
                      Ic.repeat,
                      'Restart by itself',
                      () => _restartPolicy(box, host.obj('RestartPolicy')),
                      trailing: restartWords(host.obj('RestartPolicy').str('Name')),
                    ),
                  ],
                  LinkRow(
                    Ic.braces,
                    'Inspect',
                    () => openPage<void>(
                      context,
                      JsonScreen(system: system, title: _name, path: inspectPath, query: box.at),
                    ),
                    subtitle: 'Everything Docker knows about it',
                  ),
                  if (box.stack.isNotEmpty)
                    LinkRow(Ic.layers, 'Stack', () => openStack(context, system, env, box.stack), trailing: box.stack),
                  ownershipRow(
                    context,
                    system: system,
                    control: inspect.obj('Portainer').obj('ResourceControl'),
                    resource: box.id,
                    type: 1,
                    name: _name,
                    inherited: box.stack.isNotEmpty ? 'the stack ${box.stack}' : null,
                  ),
                ]),
                if (health.raw.isNotEmpty && health.str('Status') != 'none') ...[
                  const PageHeader('Health check'),
                  FactsPanel([
                    (
                      'State',
                      switch (health.str('Status')) {
                        'healthy' => 'Healthy',
                        'unhealthy' => 'Unhealthy',
                        'starting' => 'Starting',
                        final s => s,
                      },
                    ),
                    if (health.integer('FailingStreak') > 0)
                      ('Failed', many(health.integer('FailingStreak'), 'time in a row', 'times in a row')),
                    ('Command', config.obj('Healthcheck').strs('Test').skip(1).join(' ')),
                    if (health.objs('Log').isNotEmpty) ('Last answer', first(health.objs('Log').last.str('Output'))),
                  ]),
                ],
                PageHeader(
                  'Networks',
                  trailing: can('POST', '/update')
                      ? TextButton(onPressed: () => _join(box, networks), child: const Text('Join another'))
                      : null,
                ),
                if (networks.raw.isEmpty)
                  Panel(
                    child: Text(
                      host.str('NetworkMode') == 'host' ? 'It uses the network of the host' : 'None',
                      style: context.text.bodySmall,
                    ),
                  )
                else
                  LinkPanel([
                    for (final e in networks.raw.entries)
                      LinkRow(
                        Ic.network,
                        e.key,
                        can('POST', '/update') ? () => _leave(box, e.key) : null,
                        subtitle: dots([
                          J.of(e.value).str('IPAddress'),
                          J.of(e.value).str('GlobalIPv6Address'),
                          J.of(e.value).str('MacAddress'),
                        ]),
                      ),
                  ]),
                if (box.ports.isNotEmpty) ...[
                  const PageHeader('Ports'),
                  FactsPanel([for (final (host, inner, kind) in box.ports) ('$host', 'to $inner/$kind inside')]),
                ],
                const PageHeader('Files kept outside'),
                if (mounts.isEmpty)
                  Panel(
                    child: Text(
                      'Nothing: what it writes is lost when it is removed or made again',
                      style: context.text.bodySmall,
                    ),
                  )
                else
                  FactsPanel([
                    for (final m in mounts)
                      (
                        m.str('Destination'),
                        dots([
                          m.str('Type') == 'volume' ? shortName(m.str('Name')) : m.str('Source', m.str('Type')),
                          if (!m.boolean('RW', true)) 'read only',
                        ]),
                      ),
                  ]),
                const PageHeader('Environment variables'),
                PairsPanel(readPairs(config.strs('Env').join('\n'))),
                const PageHeader('Details'),
                FactsPanel(
                  [
                    ('Command', redactCommand([...config.strs('Entrypoint'), ...config.strs('Cmd')]).join(' ')),
                    ('Works in', config.str('WorkingDir')),
                    ('User', config.str('User')),
                    ('Created', since(inspect.str('Created'))),
                    if (box.running) ('Started', since(state.str('StartedAt'))),
                    if (!box.running) ('Ended', since(state.str('FinishedAt'))),
                    if (!box.running) ('Exit code', state.str('ExitCode')),
                    if (inspect.integer('RestartCount') > 0) ('Restarted', '${inspect.integer('RestartCount')} times'),
                    ('ID', box.id),
                    ('Log', host.obj('LogConfig').str('Type')),
                    if (host.boolean('Privileged')) ('Rights', 'Full rights on the host'),
                  ],
                  mono: const {'ID'},
                ),
                if (box.labels.isNotEmpty) ...[const PageHeader('Labels'), PairsPanel(box.labels, hide: false)],
              ],
            ),
          );
        },
      ),
    );
  }

  static final _charts = <RrdChart>[
    RrdChart('CPU', [RrdLine('CPU', (s) => s.numberOrNull('cpu'), metric: Metric.cpu, primary: true)]),
    RrdChart('Memory', [RrdLine('Memory', (s) => s.numberOrNull('memory'), metric: Metric.memory, primary: true)]),
    RrdChart('Network', [
      RrdLine('In', (s) => s.numberOrNull('rx'), metric: Metric.networkIn, primary: true),
      RrdLine('Out', (s) => s.numberOrNull('tx'), metric: Metric.networkOut),
    ], unit: RrdUnit.rate),
    RrdChart('Drives', [
      RrdLine('Read', (s) => s.numberOrNull('read'), metric: Metric.networkIn, primary: true),
      RrdLine('Written', (s) => s.numberOrNull('write'), metric: Metric.networkOut),
    ], unit: RrdUnit.rate),
  ];

  Future<void> _step(BoxStep s, Box box) async {
    final ok = await runBoxStep(context, system, env, s, [box]);
    if (ok && s == BoxStep.remove && mounted) Navigator.of(context).pop();
    if (ok && (s == BoxStep.start || s == BoxStep.restart)) _use = null;
  }

  Future<void> _rename(Box box) async {
    final name = await askText(context, title: 'Rename $_name', initial: _name, action: 'Rename');
    if (name == null || name.isEmpty || name == _name || !mounted) return;
    final ok = await runCall(
      context,
      system: system,
      verb: 'POST',
      path: env.docker('/containers/${box.id}/rename'),
      values: {'name': name, ...box.at},
      label: 'Rename $_name',
      done: 'Renamed to $name',
    );
    if (ok && mounted) setState(() => _name = name);
  }

  Future<void> _recreate(Box box, J inspect) async {
    final loose = looseVolumes(inspect);
    final how = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Recreate $_name?'),
        content: Text(
          '${whereLine(context, system)}. It is stopped, removed and made again with the same settings. What was written '
          'inside is lost.'
          '${loose.isEmpty ? '' : ' The data in ${loose.join(', ')} is in a volume without a name, so the new container '
                    'starts without it. Use Edit instead to keep it.'}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Same image')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Newest image')),
        ],
      ),
    );
    if (how == null || !mounted) return;
    await runCall(
      context,
      system: system,
      verb: 'POST',
      path: '/docker/${env.id}/containers/${box.id}/recreate',
      values: {'PullImage': how, ...box.at},
      label: 'Recreate $_name',
      done: '$_name was made again',
    );
    if (mounted) unawaited(refreshGet(ref, system, env.docker('/containers/json'), allContainers));
  }

  Future<void> _commit(Box box) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Save $_name as an image',
      submit: 'Save',
      fields: const [
        FieldSpec('repo', label: 'Image name', hint: 'example.com/team/app', optional: false),
        FieldSpec('tag', label: 'Tag', fallback: 'latest'),
        FieldSpec('comment', label: 'Comment'),
      ],
      plan: const FormPlan(note: 'The image has what is written inside the container. Volumes aren’t part of it'),
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'POST',
        path: env.docker('/commit'),
        values: {'container': box.id, 'tag': 'latest', ...v, ...box.at},
        label: 'Save $_name as an image',
        done: 'Saved as ${v['repo']}:${v['tag'] ?? 'latest'}',
      ),
    ),
  );

  Future<void> _limits(Box box, J host) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Limits of $_name',
      submit: 'Save',
      fields: const [
        FieldSpec('cpus', label: 'CPUs', help: 'How many at most, like 1.5', kind: FieldKind.number, min: 0),
        FieldSpec('memory', label: 'Memory at most', hint: '512m', help: 'With k, m or g. More than that ends it'),
        FieldSpec('reserve', label: 'Memory kept for it', hint: '256m'),
      ],
      plan: const FormPlan(note: 'A limit that is set can be changed while it runs. To take one away, use Edit'),
      preset: {
        if (host.number('NanoCpus') > 0) 'cpus': _trim(host.number('NanoCpus') / 1e9),
        'memory': writeBytes(host.number('Memory')),
        'reserve': writeBytes(host.number('MemoryReservation')),
      },
      onSubmit: (context, v) async {
        final body = <String, Object?>{'MemorySwap': -1, ...box.at};
        for (final (field, key) in [('memory', 'Memory'), ('reserve', 'MemoryReservation')]) {
          final text = '${v[field] ?? ''}';
          if (text.isEmpty) continue;
          final bytes = readBytes(text);
          if (bytes == null) {
            showMessage(context, '“$text” isn’t a size. Write it like 512m or 2g');
            return false;
          }
          body[key] = bytes;
        }
        final cpus = double.tryParse('${v['cpus'] ?? ''}') ?? 0;
        if (cpus > 0) body['NanoCpus'] = (cpus * 1e9).round();
        return runCall(
          context,
          system: system,
          verb: 'POST',
          path: env.docker('/containers/${box.id}/update'),
          values: body,
          label: 'Change the limits of $_name',
          done: 'Limits changed',
        );
      },
    ),
  );

  Future<void> _restartPolicy(Box box, J now) => openPage<void>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Restart by itself',
      submit: 'Save',
      typeKey: 'Name',
      fields: const [
        FieldSpec(
          'Name',
          label: 'When',
          kind: FieldKind.choice,
          optional: false,
          options: ['no', 'always', 'unless-stopped', 'on-failure'],
          optionLabels: restartLabels,
        ),
        FieldSpec('MaximumRetryCount', label: 'Give up after', kind: FieldKind.integer, types: ['on-failure'], min: 0),
      ],
      preset: {
        'Name': now.str('Name').isEmpty ? 'no' : now.str('Name'),
        if (now.integer('MaximumRetryCount') > 0) 'MaximumRetryCount': '${now.integer('MaximumRetryCount')}',
      },
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'POST',
        path: env.docker('/containers/${box.id}/update'),
        values: {
          'RestartPolicy': {
            'Name': v['Name'],
            if (v['Name'] == 'on-failure') 'MaximumRetryCount': int.tryParse('${v['MaximumRetryCount'] ?? 0}') ?? 0,
          },
          ...box.at,
        },
        label: 'Change when $_name restarts',
        done: 'Saved',
      ),
    ),
  );

  Future<void> _join(Box box, J networks) async {
    final all = jList(await _read(env.docker('/networks')));
    if (!mounted) return;
    final names = {
      for (final n in all)
        if (!networks.has(n.str('Name')) && !const {'host', 'none', 'ingress'}.contains(n.str('Name')))
          n.str('Id'): n.str('Name'),
    };
    if (names.isEmpty) return showMessage(context, 'It is in every network there is');
    final id = await _choose('Join which network?', names);
    if (id == null || !mounted) return;
    await runCall(
      context,
      system: system,
      verb: 'POST',
      path: env.docker('/networks/$id/connect'),
      values: {'Container': box.id, ...box.at},
      label: 'Join ${names[id]}',
      done: '$_name is in ${names[id]} now',
    );
  }

  Future<String?> _choose(String title, Map<String, String> of) => showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        for (final e in of.entries)
          SimpleDialogOption(onPressed: () => Navigator.of(context).pop(e.key), child: Text(e.value)),
      ],
    ),
  );

  Future<void> _leave(Box box, String network) => runCall(
    context,
    system: system,
    verb: 'POST',
    path: env.docker('/networks/$network/disconnect'),
    values: {'Container': box.id, 'Force': false, ...box.at},
    label: 'Leave $network',
    confirm: '$_name can’t reach the other containers in $network any more, and they can’t reach it',
    confirmLabel: 'Leave',
    destructive: true,
    done: '$_name left $network',
  );

  Future<dynamic> _read(String path) async {
    try {
      final client = await ref.read(systemClientProvider(system).future);
      return await client.get(path);
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
      return null;
    }
  }
}

String _trim(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2);

extension on String {
  String get orDash => isEmpty ? 'None' : this;
}

/// A volume without a name shows as its first letters.
String shortName(String name) => RegExp(r'^[0-9a-f]{64}$').hasMatch(name) ? '${name.substring(0, 12)}…' : name;

/// Where a container keeps data in a volume without a name of its own:
/// made again by Portainer it would start with an empty one.
List<String> looseVolumes(J inspect) {
  final binds = inspect.obj('HostConfig').strs('Binds');
  final mounts = {for (final m in inspect.obj('HostConfig').objs('Mounts')) m.str('Target')};
  return [
    for (final m in inspect.objs('Mounts'))
      if (m.str('Type') == 'volume' &&
          !binds.any((b) => b.split(':').length > 1 && b.split(':')[1] == m.str('Destination')) &&
          !mounts.contains(m.str('Destination')))
        m.str('Destination'),
  ];
}

const restartLabels = {
  'no': 'Never',
  'always': 'Always',
  'unless-stopped': 'Unless I stopped it',
  'on-failure': 'When it failed',
};

String restartWords(String policy) => restartLabels[policy] ?? (policy.isEmpty ? 'Never' : policy);

/// Docker's time as words.
String since(String iso) {
  final t = DateTime.tryParse(iso);
  return t == null || t.year < 1971 ? '' : Fmt.dateTime(t.millisecondsSinceEpoch);
}

class _Use extends StatelessWidget {
  const _Use({required this.use, required this.cores});

  final BoxUse use;
  final int cores;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricBar(
          label: 'CPU',
          percent: use.cpu / (cores < 1 ? 1 : cores),
          detail: '${use.cpu.toStringAsFixed(use.cpu < 10 ? 1 : 0)}% of one core',
          metric: Metric.cpu,
        ),
        const SizedBox(height: Space.x3),
        MetricBar(
          label: 'Memory',
          percent: use.memoryPercent,
          detail: '${Fmt.bytes(use.memory)} of ${Fmt.bytes(use.limit)}',
          metric: Metric.memory,
        ),
        const SizedBox(height: Space.x3),
        Text(
          dots([
            'In ${Fmt.bytes(use.rx)}',
            'Out ${Fmt.bytes(use.tx)}',
            if (use.read + use.write > 0) 'Read ${Fmt.bytes(use.read)}, written ${Fmt.bytes(use.write)}',
            if (use.pids > 0) many(use.pids, 'process', 'processes'),
          ]),
          style: context.text.bodySmall,
        ),
      ],
    ),
  );
}

/// What runs inside a container, as `ps` shows it.
class ProcessesScreen extends ConsumerWidget {
  const ProcessesScreen({super.key, required this.system, required this.env, required this.box});

  final String system;
  final Env env;
  final Box box;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.docker('/containers/${box.id}/top');
    final value = watchGet(ref, system, path, box.at);
    return Scaffold(
      appBar: AppBar(title: const Text('Processes')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, box.at),
        builder: (context, data) {
          final j = J.of(data), titles = j.strs('Titles');
          final rows = [
            for (final r in j['Processes'] is List ? j['Processes']! as List : const <Object?>[])
              if (r is List) [for (final c in r) '$c'],
          ];
          String cell(List<String> r, Set<String> names) {
            final i = titles.indexWhere((t) => names.contains(t.toUpperCase()));
            return i < 0 || i >= r.length ? '' : r[i];
          }

          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path, box.at),
            child: ListView(
              padding: pagePadding,
              children: [
                if (rows.isEmpty) const NothingHere('Nothing runs'),
                if (rows.isNotEmpty)
                  LinkPanel([
                    for (final r in rows)
                      LinkRow(
                        Ic.terminal,
                        cell(r, const {'CMD', 'COMMAND', 'ARGS'}).isEmpty
                            ? r.join('  ')
                            : cell(r, const {'CMD', 'COMMAND', 'ARGS'}),
                        null,
                        subtitle: dots([
                          'Number ${cell(r, const {'PID'})}',
                          cell(r, const {'UID', 'USER'}),
                          if (cell(r, const {'TIME'}).isNotEmpty) 'CPU time ${cell(r, const {'TIME'})}',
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
}
