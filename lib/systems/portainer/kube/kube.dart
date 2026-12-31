import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../ui/drawings/containers.dart';
import '../../../ui/icons.dart';
import '../../../ui/widgets/status.dart';
import '../../core/system_client.dart';
import '../../state/system_actions.dart';
import '../models.dart';

/// One kind of Kubernetes object and where its API is.
class Kind {
  const Kind(this.name, this.one, this.api, this.plural, {this.namespaced = true, this.icon = Ic.box});

  /// As manifests write it.
  final String name;

  /// In words, for one of them.
  final String one;
  final String api;
  final String plural;
  final bool namespaced;
  final IconData icon;

  String list(String ns) => '$api${namespaced && ns.isNotEmpty ? '/namespaces/$ns' : ''}/$plural';
  String path(String ns, String name) => '${list(ns)}/${Uri.encodeComponent(name)}';

  static const deployment = Kind('Deployment', 'deployment', '/apis/apps/v1', 'deployments', icon: Ic.layers);
  static const statefulSet = Kind('StatefulSet', 'stateful set', '/apis/apps/v1', 'statefulsets', icon: Ic.database);
  static const daemonSet = Kind('DaemonSet', 'daemon set', '/apis/apps/v1', 'daemonsets', icon: Ic.server);
  static const pod = Kind('Pod', 'pod', '/api/v1', 'pods', icon: Ic.container);
  static const service = Kind('Service', 'service', '/api/v1', 'services', icon: Ic.waypoints);
  static const ingress = Kind('Ingress', 'ingress', '/apis/networking.k8s.io/v1', 'ingresses', icon: Ic.globe);
  static const configMap = Kind('ConfigMap', 'config map', '/api/v1', 'configmaps', icon: Ic.fileCog);
  static const secret = Kind('Secret', 'secret', '/api/v1', 'secrets', icon: Ic.keyRound);
  static const claim = Kind(
    'PersistentVolumeClaim',
    'volume claim',
    '/api/v1',
    'persistentvolumeclaims',
    icon: Ic.hardDrive,
  );
  static const volume = Kind(
    'PersistentVolume',
    'volume',
    '/api/v1',
    'persistentvolumes',
    namespaced: false,
    icon: Ic.hardDrive,
  );
  static const storageClass = Kind(
    'StorageClass',
    'storage class',
    '/apis/storage.k8s.io/v1',
    'storageclasses',
    namespaced: false,
    icon: Ic.database,
  );
  static const cronJob = Kind('CronJob', 'cron job', '/apis/batch/v1', 'cronjobs', icon: Ic.calendarClock);
  static const job = Kind('Job', 'job', '/apis/batch/v1', 'jobs', icon: Ic.listChecks);
  static const serviceAccount = Kind('ServiceAccount', 'service account', '/api/v1', 'serviceaccounts', icon: Ic.user);
  static const role = Kind('Role', 'role', '/apis/rbac.authorization.k8s.io/v1', 'roles', icon: Ic.shieldCheck);
  static const roleBinding = Kind(
    'RoleBinding',
    'role binding',
    '/apis/rbac.authorization.k8s.io/v1',
    'rolebindings',
    icon: Ic.link2,
  );
  static const clusterRole = Kind(
    'ClusterRole',
    'cluster role',
    '/apis/rbac.authorization.k8s.io/v1',
    'clusterroles',
    namespaced: false,
    icon: Ic.shieldCheck,
  );
  static const clusterRoleBinding = Kind(
    'ClusterRoleBinding',
    'cluster role binding',
    '/apis/rbac.authorization.k8s.io/v1',
    'clusterrolebindings',
    namespaced: false,
    icon: Ic.link2,
  );
  static const node = Kind('Node', 'node', '/api/v1', 'nodes', namespaced: false, icon: Ic.server);
  static const namespace = Kind('Namespace', 'namespace', '/api/v1', 'namespaces', namespaced: false, icon: Ic.folder);
  static const quota = Kind('ResourceQuota', 'quota', '/api/v1', 'resourcequotas', icon: Ic.gauge);
  static const scaler = Kind(
    'HorizontalPodAutoscaler',
    'scaling rule',
    '/apis/autoscaling/v2',
    'horizontalpodautoscalers',
    icon: Ic.scaling,
  );
  static const replicaSet = Kind('ReplicaSet', 'replica set', '/apis/apps/v1', 'replicasets', icon: Ic.layers);
  static const networkPolicy = Kind(
    'NetworkPolicy',
    'network policy',
    '/apis/networking.k8s.io/v1',
    'networkpolicies',
    icon: Ic.shieldCheck,
  );
  static const disruptionBudget = Kind(
    'PodDisruptionBudget',
    'disruption budget',
    '/apis/policy/v1',
    'poddisruptionbudgets',
    icon: Ic.shieldCheck,
  );

  static const all = [
    deployment, statefulSet, daemonSet, pod, service, ingress, configMap, secret, claim, volume, storageClass, //
    cronJob, job, serviceAccount, role, roleBinding, clusterRole, clusterRoleBinding, node, namespace, quota, scaler,
    replicaSet, networkPolicy, disruptionBudget,
  ];

  static Kind? named(String name) {
    for (final k in all) {
      if (k.name == name) return k;
    }
    return null;
  }
}

/// Labels Portainer puts on what it makes, so that it knows it again.
const ownerLabel = 'io.portainer.kubernetes.application.owner';
const configOwnerLabel = 'io.portainer.kubernetes.configuration.owner';
const noteAnnotation = 'io.portainer.kubernetes.application.note';
const drainLabel = 'io.portainer/node-status-drain';
const _applied = 'kubectl.kubernetes.io/last-applied-configuration';

const mergePatch = 'application/merge-patch+json';
const strategicPatch = 'application/strategic-merge-patch+json';
const jsonPatch = 'application/json-patch+json';

/// Changes part of an object.
Future<J> kubePatch(SystemClient client, String path, Object body, {String type = strategicPatch}) async {
  final t = ContentType.parse(type);
  try {
    return J.of(await client.send('PATCH', path, body: RawBody(t, utf8.encode(jsonEncode(body)))));
  } on ServerException catch (e) {
    // What the cluster says when a `test` in the patch fails.
    if (type == jsonPatch && e.status == 422 && e.message.contains('rejected our request')) {
      throw const ClientException('Someone changed it meanwhile. Open it again and repeat the change');
    }
    rethrow;
  }
}

/// Sends a whole manifest in place of the present one.
Future<J> kubePut(SystemClient client, String path, String yaml, {bool dryRun = false}) async => J.of(
  await client.send(
    'PUT',
    path,
    query: {if (dryRun) 'dryRun': 'All'},
    body: RawBody(ContentType('application', 'yaml'), utf8.encode(yaml)),
  ),
);

/// Runs a step on the cluster itself.
Future<bool> kubeAction(
  BuildContext context, {
  required String system,
  required Env env,
  required String id,
  required String label,
  required Future<String?> Function(SystemClient client) run,
  String? confirm,
  String? confirmLabel,
  bool destructive = false,
  String? typeToConfirm,
  String? done,
}) => runSystemAction(
  context,
  SystemAction(
    system: system,
    id: 'kube:${env.id}:$id',
    label: label,
    run: run,
    confirm: confirm,
    confirmLabel: confirmLabel,
    destructive: destructive,
    typeToConfirm: typeToConfirm,
    done: done,
  ),
);

/// An object without what only the server uses.
Map<String, Object?> tidy(J object, {bool version = false}) {
  final meta = {...object.obj('metadata').raw}..remove('managedFields');
  if (!version) {
    for (final k in ['resourceVersion', 'uid', 'generation', 'creationTimestamp', 'selfLink']) {
      meta.remove(k);
    }
  }
  final notes = {...J.of(meta['annotations']).raw}..remove(_applied);
  notes.isEmpty ? meta.remove('annotations') : meta['annotations'] = notes;
  return {
    if (object.has('apiVersion')) 'apiVersion': object['apiVersion'],
    if (object.has('kind')) 'kind': object['kind'],
    'metadata': meta,
    for (final e in object.raw.entries)
      if (!const {'apiVersion', 'kind', 'metadata'}.contains(e.key)) e.key: e.value,
  };
}

/// A moment as Kubernetes and Portainer write it, as milliseconds.
int? kubeTime(String text) {
  if (text.isEmpty || text.startsWith('0001-')) return null;
  // Go's own way: `2026-12-31 03:06:26 +0000 UTC`.
  final go = RegExp(r'^(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d)(?:\.\d+)? ([+-]\d{4})').firstMatch(text);
  return DateTime.tryParse(go == null ? text : '${go[1]}T${go[2]}${go[3]}')?.millisecondsSinceEpoch;
}

String age(String text) => kubeTime(text) == null ? '' : Fmt.ago(kubeTime(text));
String moment(String text) => kubeTime(text) == null ? '' : Fmt.dateTime(kubeTime(text));

/// `250m` or `2` as CPUs, `81269361n` too.
double cpus(String text) {
  final m = RegExp(r'^([\d.]+)([num]?)$').firstMatch(text.trim());
  final n = double.tryParse(m?[1] ?? '') ?? 0;
  return switch (m?[2]) {
    'n' => n / 1e9,
    'u' => n / 1e6,
    'm' => n / 1e3,
    _ => n,
  };
}

/// `64Mi`, `10G` or plain bytes.
double quantity(String text) {
  final m = RegExp(r'^([\d.]+(?:e\d+)?)([KkMGTPE]?i?|m)$').firstMatch(text.trim());
  final n = double.tryParse(m?[1] ?? '') ?? 0;
  final unit = m?[2] ?? '';
  if (unit.isEmpty) return n;
  if (unit == 'm') return n / 1000;
  final power = 'KMGTPE'.indexOf(unit[0].toUpperCase()) + 1, base = unit.endsWith('i') ? 1024 : 1000;
  var out = n;
  for (var i = 0; i < power; i++) {
    out *= base;
  }
  return out;
}

/// What is shown of a cluster: one namespace or all, and with or without
/// what the cluster needs for itself.
class KubeScope {
  const KubeScope({this.namespace = '', this.system = false});

  final String namespace;
  final bool system;

  bool shows(String ns, Set<String> own) => namespace.isEmpty ? system || !own.contains(ns) : ns == namespace;
}

class KubeScopeNotifier extends Notifier<KubeScope> {
  @override
  KubeScope build() => const KubeScope();

  void set(KubeScope scope) => state = scope;
}

/// Kept while the app is open, for each environment.
final kubeScopeProvider = NotifierProvider.family<KubeScopeNotifier, KubeScope, (String, int)>(
  (_) => KubeScopeNotifier(),
);

/// Reasons a container gives when it can't run.
const _bad = {
  'ImagePullBackOff',
  'ErrImagePull',
  'InvalidImageName',
  'CrashLoopBackOff',
  'CreateContainerError',
  'CreateContainerConfigError',
  'RunContainerError',
  'OOMKilled',
  'Error',
  'ContainerCannotRun',
  'DeadlineExceeded',
};

const _reasons = {
  'ImagePullBackOff': 'Can’t get its image',
  'ErrImagePull': 'Can’t get its image',
  'InvalidImageName': 'The image’s name is wrong',
  'CrashLoopBackOff': 'Keeps crashing',
  'CreateContainerConfigError': 'Its settings are wrong',
  'OOMKilled': 'Ran out of memory',
  'ContainerCreating': 'Starting',
  'PodInitializing': 'Starting',
  'Completed': 'Finished',
  'Error': 'Ended with an error',
};

String reasonWords(String reason) => _reasons[reason] ?? Fmt.state(reason);

/// One pod as the cluster describes it.
class PodInfo {
  const PodInfo(this.j);

  final J j;

  String get name => j.obj('metadata').str('name');
  String get namespace => j.obj('metadata').str('namespace');
  String get node => j.obj('spec').str('nodeName');
  J get status => j.obj('status');
  bool get going => j.obj('metadata').has('deletionTimestamp');

  List<J> get containers => j.obj('spec').objs('containers');
  List<J> get starters => j.obj('spec').objs('initContainers');
  J stateOf(String container) {
    for (final s in [...status.objs('containerStatuses'), ...status.objs('initContainerStatuses')]) {
      if (s.str('name') == container) return s;
    }
    return const J({});
  }

  int get restarts => status.objs('containerStatuses').fold(0, (a, s) => a + s.integer('restartCount'));

  static String _reason(J s) {
    final state = s.obj('state');
    final waiting = state.obj('waiting').str('reason');
    if (waiting.isNotEmpty) return waiting;
    final ended = state.obj('terminated');
    return ended.raw.isEmpty ? '' : ended.str('reason', ended.integer('exitCode') == 0 ? 'Completed' : 'Error');
  }

  /// How one container is.
  (String, Tone, Look) container(String name) {
    final s = stateOf(name), reason = _reason(s);
    if (_bad.contains(reason)) return (reasonWords(reason), Tone.danger, Look.unhealthy);
    if (reason == 'Completed') return ('Finished', Tone.idle, Look.stopped);
    if (reason.isNotEmpty) return (reasonWords(reason), Tone.busy, Look.busy);
    if (s.obj('state').has('running')) {
      return s.boolean('ready') || !s.has('ready')
          ? ('Running', Tone.success, Look.running)
          : ('Not ready', Tone.warning, Look.busy);
    }
    return ('Waiting', Tone.idle, Look.busy);
  }

  (String, Tone, Look) get state {
    if (going) return ('Stopping', Tone.busy, Look.busy);
    final phase = status.str('phase');
    if (phase == 'Succeeded') return ('Finished', Tone.idle, Look.stopped);
    for (final c in [...starters, ...containers]) {
      final got = container(c.str('name'));
      if (got.$2 == Tone.danger) return got;
    }
    if (phase == 'Failed') return (reasonWords(status.str('reason', 'Error')), Tone.danger, Look.unhealthy);
    for (final c in containers) {
      final got = container(c.str('name'));
      if (got.$2 != Tone.success) {
        if (phase == 'Pending') {
          for (final e in status.objs('conditions')) {
            if (e.str('type') == 'PodScheduled' && e.str('status') == 'False') {
              return ('No node takes it', Tone.danger, Look.unhealthy);
            }
          }
        }
        return got;
      }
    }
    return phase.isEmpty ? ('Unknown', Tone.idle, Look.unknown) : ('Running', Tone.success, Look.running);
  }

  Unit get unit => Unit(name, state.$3);
}

/// A row of Portainer's list of applications.
class AppRow {
  const AppRow(this.j);

  final J j;

  String get name => j.str('Name');
  String get namespace => j.str('ResourcePool');
  String get type => j.str('ApplicationType');
  Kind get kind => Kind.named(type) ?? Kind.pod;
  int get wanted => j.integer('TotalPodsCount');
  int get running => j.integer('RunningPodsCount');
  String get stack => j.str('StackName');
  int get stackId => j.integer('StackId');

  J get notes => j.obj('Metadata').obj('annotations');
  J get labels => j.obj('Metadata').obj('labels');

  /// The Helm release it came with.
  String get release =>
      labels.str('app.kubernetes.io/managed-by') == 'Helm' ? notes.str('meta.helm.sh/release-name') : '';

  (String, Tone, Look) get state {
    if (type == 'Pod') {
      return j.str('Status') == 'Running' || running > 0
          ? ('Running', Tone.success, Look.running)
          : (Fmt.state(j.str('Status')), Tone.idle, Look.stopped);
    }
    if (wanted == 0) return ('Scaled to none', Tone.idle, Look.stopped);
    if (running == wanted) return ('Running', Tone.success, Look.running);
    return running == 0
        ? ('Down', Tone.danger, Look.unhealthy)
        : ('$running of $wanted running', Tone.warning, Look.busy);
  }
}
