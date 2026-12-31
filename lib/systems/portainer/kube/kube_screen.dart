import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../ui/drawings/drawing.dart';
import '../../../ui/drawings/servers.dart';
import '../../../ui/icons.dart';
import '../../../ui/terminal/live_terminal.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../areas/api_browser.dart';
import '../../areas/area.dart';
import '../../areas/area_screens.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import '../../ui/pages.dart';
import '../docker_screen.dart' show watchEnvironment;
import '../environment_areas.dart';
import '../models.dart';
import '../templates.dart' show CustomTemplatesScreen;
import 'access.dart';
import 'apps.dart';
import 'config.dart';
import 'deploy.dart';
import 'helm.dart';
import 'jobs.dart';
import 'kube.dart';
import 'lists.dart';
import 'namespaces.dart';
import 'network.dart';
import 'nodes.dart';
import 'object_screen.dart';
import 'pods.dart';
import 'setup.dart';
import 'storage.dart';

/// One Kubernetes environment.
class KubeScreen extends ConsumerWidget {
  const KubeScreen({super.key, required this.system, required this.first});

  final String system;
  final Env first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final env = watchEnvironment(ref, system, first);
    final path = env.kubeInfo('/version');
    final value = watchGet(ref, system, path);
    final tabs = <(String, Widget)>[
      ('Overview', KubeOverview(system: system, env: env, version: J.of(value.value))),
      ('Apps', AppsView(system: system, env: env)),
      ('Pods', PodsView(system: system, env: env)),
      ('Helm', ReleasesView(system: system, env: env)),
      ('Services', ServicesList(system: system, env: env)),
      ('Ingresses', IngressList(system: system, env: env)),
      ('Config maps', ConfigView(system: system, env: env, secret: false)),
      ('Secrets', ConfigView(system: system, env: env, secret: true)),
      ('Volume claims', ClaimsList(system: system, env: env)),
      (
        'More',
        ListView(
          padding: pagePadding,
          children: [EntryGroups(system: system, groups: _groups(env), place: env.place)],
        ),
      ),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(env.name, overflow: TextOverflow.ellipsis),
          actions: [NamespaceButton(system: system, env: env)],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final (t, _) in tabs) Tab(text: t)],
          ),
        ),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, path),
          builder: (context, _) => TabBarView(children: [for (final (_, w) in tabs) w]),
        ),
      ),
    );
  }

  List<(String, List<Entry>)> _groups(Env env) {
    bool admin(SystemAccess a, Place p) => a.may('admin');
    Widget list(String title, String s, Widget child) => Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [NamespaceButton(system: s, env: env)],
      ),
      body: child,
    );
    return [
      (
        'Start something',
        [
          PageEntry(
            'New app',
            Ic.plus,
            (s, p) => NewAppScreen(system: s, env: env),
            subtitle: 'Form, YAML, Helm or git',
          ),
          PageEntry(
            'Custom templates',
            Ic.layoutTemplate,
            (s, p) => CustomTemplatesScreen(system: s, env: env, swarm: false, kube: true),
            subtitle: 'Manifests kept in Portainer',
          ),
          PageEntry(
            'kubectl shell',
            Ic.squareTerminal,
            (s, p) => KubectlShell(system: s, env: env),
            subtitle: 'kubectl and helm, ready to type',
          ),
        ],
      ),
      (
        'Work',
        [
          PageEntry(
            'Stacks',
            Ic.layers,
            (s, p) => list('Stacks', s, KubeStacks(system: s, env: env)),
            subtitle: 'Apps that belong together',
          ),
          PageEntry(
            'Cron jobs',
            Ic.calendarClock,
            (s, p) => list('Cron jobs', s, CronJobsList(system: s, env: env)),
            subtitle: 'Start by the clock',
          ),
          PageEntry('Jobs', Ic.listChecks, (s, p) => list('Jobs', s, JobsList(system: s, env: env))),
        ],
      ),
      (
        'Storage',
        [
          PageEntry(
            'Volumes',
            Ic.hardDrive,
            (s, p) => list('Volumes', s, VolumesList(system: s, env: env)),
            when: admin,
          ),
          PageEntry(
            'Storage classes',
            Ic.database,
            (s, p) => list('Storage classes', s, ClassesList(system: s, env: env)),
            when: admin,
            subtitle: 'Where new volumes are made',
          ),
        ],
      ),
      (
        'Cluster',
        [
          PageEntry('Namespaces', Ic.folders, (s, p) => NamespacesScreen(system: s, env: env)),
          PageEntry('Nodes', Ic.server, (s, p) => NodesScreen(system: s, env: env)),
          PageEntry(
            'Events',
            Ic.activity,
            (s, p) => KubeEventsScreen(system: s, env: env),
            when: admin,
          ),
          PageEntry(
            'Access in the cluster',
            Ic.shieldCheck,
            (s, p) => AccessLists(system: s, env: env),
            when: admin,
            subtitle: 'Service accounts, roles and who has them',
          ),
          PageEntry(
            'Setup',
            Ic.settings2,
            (s, p) => KubeSetupScreen(system: s, env: env),
            when: admin,
            subtitle: 'Metrics, load balancers and storage for apps',
          ),
          PageEntry(
            'Ingress classes',
            Ic.globe,
            (s, p) => IngressClassesScreen(system: s, env: env),
            when: admin,
            subtitle: 'Which ones apps may use',
          ),
          PageEntry(
            'kubeconfig',
            Ic.fileKey,
            (s, p) => KubeconfigScreen(system: s, env: env),
            subtitle: 'For kubectl on a computer',
          ),
        ],
      ),
      ('Environment', environmentEntries(env)),
      ('Everything else', [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s, place: p))]),
    ];
  }
}

/// The cluster at a glance.
class KubeOverview extends ConsumerWidget {
  const KubeOverview({super.key, required this.system, required this.env, required this.version});

  final String system;
  final Env env;
  final J version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = DefaultTabController.of(context);
    final counts = J.of(watchGet(ref, system, env.kubeInfo('/dashboard')).value);
    final nodes = watchNodes(ref, system, env);
    final reserved = J.of(watchGet(ref, system, env.kubeInfo('/metrics/applications_resources')).value);
    final apps = jList(watchGet(ref, system, env.kubeInfo('/applications')).value).map(AppRow.new).toList();
    final trouble = apps.where((a) => a.state.$2 == Tone.danger || a.state.$2 == Tone.warning).toList();
    final cores = nodes.fold(0.0, (a, n) => a + n.cores), memory = nodes.fold(0.0, (a, n) => a + n.memory);
    final usedCpu = nodes.fold(0.0, (a, n) => a + cpus(n.usage.str('cpu', '0')));
    final usedMemory = nodes.fold(0.0, (a, n) => a + quantity(n.usage.str('memory', '0')));
    final measured = nodes.any((n) => n.usage.raw.isNotEmpty);
    double part(double a, double b) => b <= 0 ? 0 : (a / b * 100).clamp(0, 100).toDouble();
    return RefreshIndicator(
      onRefresh: () => Future.wait([
        for (final p in ['/dashboard', '/nodes', '/applications', '/metrics/nodes'])
          refreshGet(ref, system, env.kubeInfo(p)),
      ]),
      child: ListView(
        padding: pagePadding,
        children: [
          if (nodes.isNotEmpty)
            Center(
              child: DrawingView(
                nodes.length == 1
                    ? ServerDrawing(nodes.first.figures)
                    : RackDrawing([for (final n in nodes) n.figures]),
                maxWidth: 260,
                maxHeight: 260,
              ),
            ),
          for (final a in trouble.take(5))
            InlineNotice(
              '${a.name} in ${a.namespace}: ${a.state.$1.toLowerCase()}',
              tone: a.state.$2 == Tone.danger ? NoticeTone.danger : NoticeTone.warning,
              margin: const EdgeInsets.only(bottom: Space.x2),
              action: TextButton(onPressed: () => openApp(context, system, env, a), child: const Text('Open')),
            ),
          if (trouble.length > 5) Text('and ${trouble.length - 5} more', style: context.text.bodySmall),
          if (nodes.isNotEmpty)
            Panel(
              child: Column(
                spacing: Space.x3,
                children: [
                  if (measured) ...[
                    MetricBar(label: 'CPU used', percent: part(usedCpu, cores), detail: _of(usedCpu, cores)),
                    MetricBar(
                      label: 'Memory used',
                      percent: part(usedMemory, memory),
                      detail: '${Fmt.bytes(usedMemory)} of ${Fmt.bytes(memory)}',
                    ),
                  ],
                  if (reserved.raw.isNotEmpty) ...[
                    MetricBar(
                      label: 'CPU promised to apps',
                      percent: part(reserved.number('CpuRequest'), cores),
                      detail: _of(reserved.number('CpuRequest'), cores),
                    ),
                    MetricBar(
                      label: 'Memory promised to apps',
                      percent: part(reserved.number('MemoryRequest'), memory),
                      detail: '${Fmt.bytes(reserved.number('MemoryRequest'))} of ${Fmt.bytes(memory)}',
                    ),
                  ],
                ],
              ),
            ),
          const PageHeader('What there is'),
          LinkPanel([
            LinkRow(Ic.layers, 'Apps', () => tab.animateTo(1), trailing: _n(counts, 'applicationsCount')),
            LinkRow(Ic.waypoints, 'Services', () => tab.animateTo(4), trailing: _n(counts, 'servicesCount')),
            LinkRow(Ic.globe, 'Ingresses', () => tab.animateTo(5), trailing: _n(counts, 'ingressesCount')),
            LinkRow(Ic.fileCog, 'Config maps', () => tab.animateTo(6), trailing: _n(counts, 'configMapsCount')),
            LinkRow(Ic.keyRound, 'Secrets', () => tab.animateTo(7), trailing: _n(counts, 'secretsCount')),
            LinkRow(Ic.hardDrive, 'Volume claims', () => tab.animateTo(8), trailing: _n(counts, 'volumesCount')),
            LinkRow(
              Ic.folders,
              'Namespaces',
              () => openPage<void>(context, NamespacesScreen(system: system, env: env)),
              trailing: _n(counts, 'namespacesCount'),
            ),
          ]),
          if (nodes.isNotEmpty) ...[
            PageHeader('Nodes (${nodes.length})'),
            LinkPanel([for (final n in nodes) nodeRow(context, system, env, n)]),
          ],
          const PageHeader('Cluster'),
          FactsPanel(
            [
              ('Kubernetes', version.str('gitVersion')),
              ('Runs on', version.str('platform')),
              ('Connected by', env.kind),
              ('Address', env.j.str('URL')),
            ],
            mono: const {'Address'},
          ),
        ],
      ),
    );
  }

  static String _n(J counts, String key) => counts.has(key) ? '${counts.integer(key)}' : '';
  static String _of(double a, double b) => '${a.toStringAsFixed(2)} of ${dots([many(b.round(), 'core')])}';
}

/// kubectl in a pod of its own, which Portainer removes afterwards.
class KubectlShell extends ConsumerWidget {
  const KubectlShell({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) => LiveTerminalScreen(
    title: 'kubectl',
    subtitle: env.name,
    hint: 'A pod with kubectl and helm, for an hour at most. It is removed when you leave',
    quiet: 'The pod for the shell still starts. Its image may have to be downloaded first',
    connect: () async => openKubePipe(
      await ref.read(systemClientProvider(system).future),
      env,
      '/websocket/kubernetes-shell',
      {'endpointId': env.id},
    ),
  );
}
