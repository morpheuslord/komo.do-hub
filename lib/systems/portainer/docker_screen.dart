import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/machines.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'container_screen.dart';
import 'containers.dart';
import 'environment_areas.dart';
import 'events_screen.dart';
import 'files_screen.dart';
import 'host_screen.dart';
import 'images.dart';
import 'models.dart';
import 'networks.dart';
import 'stacks.dart';
import 'swarm.dart';
import 'templates.dart';
import 'volumes.dart';

/// Reads an environment again, so that its state here stays current.
Env watchEnvironment(WidgetRef ref, String system, Env first) {
  final j = J.of(watchGet(ref, system, '/endpoints/${first.id}').value);
  return j.has('Id') ? Env(j) : first;
}

const allContainers = {'all': true};

/// One Docker, Swarm or Podman environment.
class DockerScreen extends ConsumerWidget {
  const DockerScreen({super.key, required this.system, required this.first});

  final String system;
  final Env first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final env = watchEnvironment(ref, system, first);
    final info = watchGet(ref, system, env.docker('/info'));
    final i = J.of(info.value);
    // Only a manager of a swarm knows its services and nodes.
    final swarm = i.obj('Swarm').boolean('ControlAvailable');
    final tabs = <(String, Widget)>[
      ('Overview', DockerOverview(system: system, env: env, info: i, swarm: swarm)),
      ('Stacks', StacksView(system: system, env: env, swarm: swarm)),
      if (swarm) ('Services', ServicesView(system: system, env: env)),
      ('Containers', ContainersView(system: system, env: env, info: i)),
      ('Images', ImagesView(system: system, env: env)),
      ('Volumes', VolumesView(system: system, env: env)),
      ('Networks', NetworksView(system: system, env: env, swarm: swarm)),
      (
        'More',
        ListView(
          padding: pagePadding,
          children: [EntryGroups(system: system, groups: _groups(env, i, swarm), place: env.place)],
        ),
      ),
    ];
    return DefaultTabController(
      key: ValueKey(tabs.length),
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(env.name),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final (t, _) in tabs) Tab(text: t)],
          ),
        ),
        body: SystemBody(
          system: system,
          value: info,
          onRetry: () => refreshGet(ref, system, env.docker('/info')),
          builder: (context, _) => TabBarView(children: [for (final (_, w) in tabs) w]),
        ),
      ),
    );
  }

  List<(String, List<Entry>)> _groups(Env env, J info, bool swarm) => [
    (
      'Start something',
      [
        PageEntry(
          'App templates',
          Ic.layoutTemplate,
          (s, p) => TemplatesScreen(system: s, env: env, swarm: swarm),
          reads: '/templates',
          subtitle: 'Ready made apps to deploy',
        ),
        PageEntry(
          'Custom templates',
          Ic.fileCode,
          (s, p) => CustomTemplatesScreen(system: s, env: env, swarm: swarm),
          reads: '/custom_templates',
          subtitle: 'Compose files kept in Portainer',
        ),
      ],
    ),
    if (swarm) ('Swarm', swarmEntries(env)),
    (
      'Host',
      [
        PageEntry(
          'Host',
          Ic.server,
          (s, p) => HostScreen(system: s, env: env),
          subtitle: 'The machine and its engine',
        ),
        PageEntry(
          'Events',
          Ic.activity,
          (s, p) => EventsScreen(system: s, env: env),
          subtitle: 'What the engine did lately',
        ),
        if (env.isAgent && !swarm)
          PageEntry(
            'Files of the host',
            Ic.folder,
            (s, p) => FilesScreen(system: s, env: env, title: 'Files of ${env.name}', root: '/host'),
            when: (a, p) => a.may('admin') && env.j.obj('SecuritySettings').boolean('enableHostManagementFeatures'),
            subtitle: 'Everything on the machine, with full rights',
          ),
      ],
    ),
    ('Environment', environmentEntries(env)),
    ('Everything else', [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s, place: p))]),
  ];
}

/// The environment at a glance: the machine, how much runs on it and what
/// needs a look.
class DockerOverview extends ConsumerWidget {
  const DockerOverview({super.key, required this.system, required this.env, required this.info, required this.swarm});

  final String system;
  final Env env;
  final J info;
  final bool swarm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = DefaultTabController.of(context);
    final counts = J.of(watchGet(ref, system, '/docker/${env.id}/dashboard').value);
    final list = watchGet(ref, system, env.docker('/containers/json'), allContainers);
    final boxes = jList(list.value).map(Box.new).toList()..sort((a, b) => a.name.compareTo(b.name));
    final trouble = boxes.where((b) => b.state.$2 == Tone.danger).toList();
    final c = counts.obj('containers'), images = counts.obj('images');
    final use = env.snapshot.obj('PerformanceMetrics');
    void go(int i) => tab.animateTo(i);
    final o = swarm ? 1 : 0;
    return RefreshIndicator(
      onRefresh: () => Future.wait([
        refreshGet(ref, system, '/docker/${env.id}/dashboard'),
        refreshGet(ref, system, env.docker('/containers/json'), allContainers),
        refreshGet(ref, system, env.docker('/info')),
        refreshGet(ref, system, '/endpoints/${env.id}'),
      ]),
      child: ListView(
        padding: pagePadding,
        children: [
          Center(
            child: DrawingView(
              ServerDrawing(
                ServerFigures(
                  name: env.name,
                  link: env.link,
                  cpu: use.number('CPUUsage'),
                  memory: use.number('MemoryUsage'),
                  disk: 0,
                  traffic: info.integer('ContainersRunning') > 0,
                ),
              ),
              maxWidth: 260,
            ),
          ),
          if (info.obj('Swarm').str('LocalNodeState') == 'active' && !swarm)
            const InlineNotice(
              'This machine is a worker of a swarm. Services and nodes can only be managed on a manager',
              margin: EdgeInsets.only(bottom: Space.x3),
            ),
          for (final b in trouble.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x2),
              child: BoxTile(system: system, env: env, box: b),
            ),
          if (trouble.length > 5)
            InlineNotice(
              '${trouble.length - 5} more containers in trouble',
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(bottom: Space.x2),
              action: TextButton(onPressed: () => go(2 + o), child: const Text('Show')),
            ),
          LinkPanel([
            LinkRow(Ic.layers, 'Stacks', () => go(1), trailing: '${counts.integer('stacks')}'),
            if (swarm) LinkRow(Ic.boxes, 'Services', () => go(2), trailing: '${counts.integer('services')}'),
            LinkRow(
              Ic.container,
              'Containers',
              () => go(2 + o),
              trailing: '${c.integer('running')} of ${c.integer('total')} on',
              subtitle: dots([
                if (c.integer('unhealthy') > 0) '${c.integer('unhealthy')} unhealthy',
                if (c.integer('healthy') > 0) '${c.integer('healthy')} healthy',
              ]).nullIfEmpty,
            ),
            LinkRow(
              Ic.disc3,
              'Images',
              () => go(3 + o),
              trailing: '${images.integer('total')}, ${Fmt.bytes(images.number('size'))}',
            ),
            LinkRow(Ic.hardDrive, 'Volumes', () => go(4 + o), trailing: '${counts.integer('volumes')}'),
            LinkRow(Ic.network, 'Networks', () => go(5 + o), trailing: '${counts.integer('networks')}'),
          ]),
          if (boxes.isNotEmpty) ...[
            const PageHeader('Everything on it'),
            ContainerFloor(system: system, env: env, boxes: boxes),
          ],
          const PageHeader('Machine'),
          FactsPanel(
            [
              ('Engine', dots([env.isPodman ? 'Podman' : 'Docker', info.str('ServerVersion')])),
              ('System', dots([info.str('OperatingSystem'), info.str('Architecture')])),
              ('CPU', many(info.integer('NCPU'), 'core')),
              ('Memory', Fmt.bytes(info.number('MemTotal'))),
              ('Address', env.j.str('URL')),
              ('Agent', env.j.obj('Agent').str('Version')),
            ],
            mono: const {'Address'},
          ),
          for (final w in info.strs('Warnings').take(4)) InlineNotice(w, margin: const EdgeInsets.only(top: Space.x2)),
        ],
      ),
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

/// Containers as blocks on one floor. A tap picks one, a second opens it.
class ContainerFloor extends StatefulWidget {
  const ContainerFloor({super.key, required this.system, required this.env, required this.boxes});

  final String system;
  final Env env;
  final List<Box> boxes;

  @override
  State<ContainerFloor> createState() => _ContainerFloorState();
}

class _ContainerFloorState extends State<ContainerFloor> {
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final boxes = widget.boxes, i = _picked;
    final b = i == null || i >= boxes.length ? null : boxes[i];
    return Panel(
      child: Column(
        children: [
          DrawingView(
            FloorDrawing(widget.env.name, [for (final b in boxes) Block(b.name, b.look, kind: BlockKind.container)]),
            maxWidth: 340,
            picked: i,
            onPick: (i) => _picked == i
                ? unawaited(openContainer(context, widget.system, widget.env, boxes[i]))
                : setState(() => _picked = i),
          ),
          if (b != null)
            TextButton(
              onPressed: () => openContainer(context, widget.system, widget.env, b),
              child: Text('${b.name}: ${b.state.$1.toLowerCase()}'),
            )
          else
            Text(
              boxes.length > FloorDrawing.cap
                  ? 'The first ${FloorDrawing.cap} of ${boxes.length}. Tap one to see which it is'
                  : 'Tap one to see which it is',
              style: context.text.bodySmall,
            ),
        ],
      ),
    );
  }
}
