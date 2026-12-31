import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/forms.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../core/system_client.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../forms/form_model.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'app_form.dart' show ownerOf;
import 'apps.dart' show openApp;
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();

const _quotaFields = [
  FieldSpec(
    'cpu',
    label: 'CPUs for all its apps together',
    hint: '2',
    help: 'No limit when empty. 500m is half a core',
  ),
  FieldSpec('memory', label: 'Memory for all its apps together', hint: '4Gi'),
];

/// The parts a cluster is divided into.
class NamespacesScreen extends ConsumerWidget {
  const NamespacesScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admin = watchAccess(ref, system).may('admin');
    return Scaffold(
      appBar: AppBar(title: const Text('Namespaces')),
      body: KubeRows(
        system: system,
        env: env,
        path: env.kubeInfo('/namespaces'),
        query: const {'withResourceQuota': true, 'withUnhealthyEvents': true},
        what: 'namespaces',
        namespaceKey: '',
        isSystem: (j) => j.boolean('IsSystem'),
        addLabel: 'New namespace',
        add: !admin ? null : (context) => openPage<void>(context, _NewNamespace(system: system, env: env)),
        row: (context, j) => LinkRow(
          Ic.folder,
          j.str('Name'),
          () => openPage<void>(context, NamespaceScreen(system: system, env: env, first: j)),
          subtitle: dots([
            if (j.obj('Status').str('phase') == 'Terminating') 'being removed',
            if (j.boolean('IsSystem')) 'for the cluster itself',
            if (j.obj('ResourceQuota').raw.isNotEmpty) 'limited',
            if (j.integer('UnhealthyEventCount') > 0)
              many(j.integer('UnhealthyEventCount'), 'warning lately', 'warnings lately'),
            j.str('NamespaceOwner'),
          ]),
        ),
      ),
    );
  }
}

class _NewNamespace extends ConsumerWidget {
  const _NewNamespace({required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = env.j.obj('Kubernetes').obj('Configuration');
    final perSpace = config.boolean('IngressAvailabilityPerNamespace');
    return FieldsFormScreen(
      system: system,
      title: 'New namespace',
      submit: 'Create',
      place: env.place,
      fields: [
        const FieldSpec('name', label: 'Name', hint: 'shop', optional: false),
        ..._quotaFields,
        if (perSpace) const FieldSpec('classes', label: 'Ingress classes its apps may use', kind: FieldKind.list),
        const FieldSpec(
          'registries',
          label: 'Registries it may use',
          kind: FieldKind.list,
          format: 'registry',
          help: 'Portainer keeps their logins as secrets in it',
        ),
        const FieldSpec('notes', label: 'Annotations', multiline: true, hint: 'team=web'),
      ],
      plan: FormPlan(
        note: 'With a limit, every app in it has to say how much CPU and memory it wants',
        pickers: {
          'classes': (s) async => [
            for (final c in jList(await s.client.get(env.kubeInfo('/ingresscontrollers'))))
              Choice(c.str('ClassName', c.str('Name')), detail: c.str('Type')),
          ],
        },
      ),
      onSubmit: (context, v) {
        final name = _t(v, 'name');
        if (!RegExp(r'^[a-z0-9](?:[-a-z0-9]{0,61}[a-z0-9])?$').hasMatch(name)) {
          throw const ClientException('A name has only small letters, digits and -');
        }
        return kubeAction(
          context,
          system: system,
          env: env,
          id: 'namespace:$name',
          label: 'Create $name',
          done: '$name is there',
          run: (client) async {
            final me = J.of(await client.get('/users/me')).str('Username');
            await client.post(
              env.kubeInfo('/namespaces'),
              body: {
                'Name': name,
                'Owner': ownerOf(me),
                'Annotations': readPairs('${v['notes'] ?? ''}'),
                // Portainer fails when it is left out.
                'ResourceQuota': {
                  'enabled': _t(v, 'cpu').isNotEmpty || _t(v, 'memory').isNotEmpty,
                  'cpu': _t(v, 'cpu').isEmpty ? '0' : _t(v, 'cpu'),
                  'memory': _t(v, 'memory').isEmpty ? '0' : _t(v, 'memory'),
                },
              },
            );
            Set<String> picked(String k) => {for (final e in v[k] is List ? v[k]! as List : const <Object?>[]) '$e'};
            try {
              if (perSpace) {
                final path = env.kubeInfo('/namespaces/$name/ingresscontrollers'), on = picked('classes');
                final all = jList(await client.get(path));
                if (all.isNotEmpty) {
                  await client.put(
                    path,
                    body: [
                      for (final c in all) {...c.raw, 'Availability': on.contains(c.str('ClassName', c.str('Name')))},
                    ],
                  );
                }
              }
              await _openRegistries(client, env, name, picked('registries'));
            } on SystemException catch (e) {
              throw ClientException('$name is there, but not everything could be set: ${e.message}');
            }
            return null;
          },
        );
      },
    );
  }
}

/// Lets [name] use exactly the registries [on], and leaves every other
/// namespace as it is.
Future<void> _openRegistries(SystemClient client, Env env, String name, Set<String> on) async {
  for (final r in jList(await client.get('/endpoints/${env.id}/registries'))) {
    final id = '${r.integer('Id')}', now = r.obj('RegistryAccesses').obj('${env.id}').strs('Namespaces');
    if (now.contains(name) == on.contains(id)) continue;
    await client.put(
      '/endpoints/${env.id}/registries/$id',
      body: {
        'Namespaces': [
          for (final n in now)
            if (n != name) n,
          if (on.contains(id)) name,
        ],
      },
    );
  }
}

/// One namespace: its limits, who may use it, and what is in it.
class NamespaceScreen extends ConsumerWidget {
  const NamespaceScreen({super.key, required this.system, required this.env, required this.first});

  final String system;
  final Env env;
  final J first;

  String get name => first.str('Name');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo('/namespaces/$name');
    const query = {'withResourceQuota': true};
    final value = watchGet(ref, system, path, query);
    final n = value.hasValue ? J.of(value.value) : first;
    final quotas = [
      for (final q in J.of(watchGet(ref, system, env.kube(Kind.quota.list(name))).value).objs('items')) q,
    ];
    final apps = [
      for (final a in jList(watchGet(ref, system, env.kubeInfo('/applications'), {'namespace': name}).value)) AppRow(a),
    ]..sort((a, b) => a.name.compareTo(b.name));
    final rbac = watchGet(ref, system, env.kubeInfo('/rbac_enabled')).value != false;
    final admin = watchAccess(ref, system).may('admin');
    final isSystem = n.boolean('IsSystem'), fixed = isSystem || n.boolean('IsDefault') || name == 'default';
    final config = env.j.obj('Kubernetes').obj('Configuration');
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          if (admin && !fixed)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await kubeAction(
                  context,
                  system: system,
                  env: env,
                  id: 'namespace-remove:$name',
                  label: 'Remove $name',
                  confirm:
                      'Everything in it is deleted from ${env.name} for good: apps, config maps, secrets and volume '
                      'claims, usually with what is saved in them',
                  confirmLabel: 'Remove everything',
                  destructive: true,
                  typeToConfirm: name,
                  done: '$name is being removed',
                  run: (client) async {
                    await client.delete(env.kubeInfo('/namespaces'), body: [name]);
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
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            FactsPanel([
              ('State', n.obj('Status').str('phase') == 'Terminating' ? 'Being removed' : 'In use'),
              ('Kind', isSystem ? 'For the cluster itself' : 'For apps'),
              ('Made', moment(n.str('CreationDate'))),
              ('Made by', n.str('NamespaceOwner')),
            ]),
            for (final q in quotas) ...[
              PageHeader(
                q.obj('metadata').str('name') == 'portainer-rq-$name'
                    ? 'Limits'
                    : 'Limits: ${q.obj('metadata').str('name')}',
              ),
              Panel(
                child: Column(
                  spacing: Space.x3,
                  children: [
                    for (final e in q.obj('status').strMap('hard').entries)
                      MetricBar(
                        label: _quotaWords[e.key] ?? e.key,
                        percent: quantity(e.value) <= 0
                            ? 0
                            : (_amount(e.key, q.obj('status').strMap('used')[e.key] ?? '0') /
                                      _amount(e.key, e.value) *
                                      100)
                                  .clamp(0, 100)
                                  .toDouble(),
                        detail: '${q.obj('status').strMap('used')[e.key] ?? '0'} of ${e.value}',
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            LinkPanel([
              LinkRow(Ic.eye, 'Show only this namespace', () {
                final key = (system, env.id);
                ref.read(kubeScopeProvider(key).notifier).set(KubeScope(namespace: name, system: isSystem));
                showMessage(context, 'Every list shows only $name now');
              }),
              if (admin && !fixed) ...[
                LinkRow(Ic.gauge, 'Limits', () => _limits(context, quotas), subtitle: 'CPU and memory of all its apps'),
                if (rbac)
                  LinkRow(
                    Ic.users,
                    'Who may use it',
                    () => openPage<void>(context, NamespaceAccess(system: system, env: env, name: name)),
                  ),
              ],
              if (admin && name == 'default' && config.boolean('RestrictDefaultNamespace') && rbac)
                LinkRow(
                  Ic.users,
                  'Who may use it',
                  () => openPage<void>(context, NamespaceAccess(system: system, env: env, name: name)),
                ),
              if (admin && name != 'default')
                LinkRow(
                  Ic.shipWheel,
                  isSystem ? 'It is for apps' : 'It is for the cluster itself',
                  () => runCall(
                    context,
                    system: system,
                    verb: 'PUT',
                    path: env.kubeInfo('/namespaces/$name/system'),
                    values: {'system': !isSystem},
                    label: isSystem ? 'Show $name as a normal one' : 'Mark $name as the cluster’s own',
                    confirm: isSystem ? null : 'It is hidden from the lists, and who may use it is forgotten',
                    confirmLabel: 'Mark it',
                    done: 'Saved',
                  ),
                  subtitle: isSystem ? 'Show it like the others' : 'Hides it from the lists',
                ),
              if (admin && config.boolean('IngressAvailabilityPerNamespace'))
                LinkRow(
                  Ic.globe,
                  'Ingress classes',
                  () => openPage<void>(context, IngressClassesScreen(system: system, env: env, namespace: name)),
                ),
              if (admin && !isSystem)
                LinkRow(
                  Ic.library,
                  'Registries',
                  () => openPage<void>(context, _NamespaceRegistries(system: system, env: env, name: name)),
                  subtitle: 'Whose logins its apps may use',
                ),
              ...objectLinks(context, system, env, Kind.namespace, '', name, uid: n.str('Id')),
            ]),
            if (apps.isNotEmpty) ...[
              PageHeader('Apps (${apps.length})'),
              LinkPanel([
                for (final a in apps)
                  LinkRow(
                    Ic.layers,
                    a.name,
                    () => openApp(context, system, env, a),
                    subtitle: dots([
                      a.state.$1,
                      a.stack,
                      if (a.j.obj('Resource').number('CpuRequest') > 0)
                        '${a.j.obj('Resource').number('CpuRequest')} CPU promised',
                      if (a.j.obj('Resource').number('MemoryRequest') > 0)
                        '${Fmt.bytes(a.j.obj('Resource').number('MemoryRequest'))} promised',
                    ]),
                    trailing: a.type == 'Pod' ? 'pod' : '${a.running}/${a.wanted}',
                    tone: a.state.$2 == Tone.danger ? Tone.danger : null,
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }

  /// CPU counts in cores, everything else in what it says.
  static double _amount(String key, String text) => key.contains('cpu') ? cpus(text) : quantity(text);

  static const _quotaWords = {
    'requests.cpu': 'CPU promised',
    'limits.cpu': 'CPU at most',
    'requests.memory': 'Memory promised',
    'limits.memory': 'Memory at most',
    'pods': 'Pods',
    'services': 'Services',
    'services.loadbalancers': 'Load balancers',
    'requests.storage': 'Storage',
    'persistentvolumeclaims': 'Volume claims',
  };

  Future<void> _limits(BuildContext context, List<J> quotas) {
    final id = 'portainer-rq-$name';
    final now = quotas.where((q) => q.obj('metadata').str('name') == id).firstOrNull;
    final hard = now?.obj('spec').strMap('hard') ?? const <String, String>{};
    final used = now?.obj('status').strMap('used') ?? const <String, String>{};
    return openPage<void>(
      context,
      FieldsFormScreen(
        system: system,
        title: 'Limits of $name',
        submit: 'Save',
        fields: _quotaFields,
        preset: {'cpu': hard['limits.cpu'] ?? '', 'memory': hard['limits.memory'] ?? ''},
        plan: const FormPlan(note: 'With a limit, every app in it has to say how much CPU and memory it wants'),
        onSubmit: (context, v) {
          final cpu = _t(v, 'cpu'), memory = _t(v, 'memory');
          final less =
              (cpu.isNotEmpty && cpus(cpu) < cpus(used['limits.cpu'] ?? '0')) ||
              (memory.isNotEmpty && quantity(memory) < quantity(used['limits.memory'] ?? '0'));
          final next = {
            if (cpu.isNotEmpty) ...{'requests.cpu': cpu, 'limits.cpu': cpu},
            if (memory.isNotEmpty) ...{'requests.memory': memory, 'limits.memory': memory},
          };
          return kubeAction(
            context,
            system: system,
            env: env,
            id: 'quota:$name',
            label: 'Change the limits of $name',
            confirm: less ? 'Its apps use more than that already. They keep running, but no new pod starts' : null,
            confirmLabel: 'Save',
            done: 'Saved',
            // Straight to the cluster: Portainer's own way would wipe the
            // labels of the namespace.
            run: (client) async {
              final at = env.kube(Kind.quota.path(name, id));
              if (next.isEmpty) {
                if (now != null) await client.delete(at);
              } else if (now == null) {
                await client.post(
                  env.kube(Kind.quota.list(name)),
                  body: {
                    'apiVersion': 'v1',
                    'kind': 'ResourceQuota',
                    'metadata': {'name': id, 'namespace': name},
                    'spec': {'hard': next},
                  },
                );
              } else {
                await kubePatch(client, at, {
                  'spec': {
                    'hard': {for (final k in hard.keys) k: null, ...next},
                  },
                }, type: mergePatch);
              }
              return null;
            },
          );
        },
      ),
    );
  }
}

/// Which registries apps of a namespace may use.
class _NamespaceRegistries extends ConsumerWidget {
  const _NamespaceRegistries({required this.system, required this.env, required this.name});

  final String system;
  final Env env;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/endpoints/${env.id}/registries';
    final value = watchGet(ref, system, path);
    if (!value.hasValue) {
      return Scaffold(
        appBar: AppBar(title: Text('Registries of $name')),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, path),
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
    }
    return FieldsFormScreen(
      system: system,
      title: 'Registries of $name',
      submit: 'Save',
      place: env.place,
      fields: const [FieldSpec('registries', label: 'Registries', kind: FieldKind.list, format: 'registry')],
      preset: {
        'registries': [
          for (final r in jList(value.value))
            if (r.obj('RegistryAccesses').obj('${env.id}').strs('Namespaces').contains(name)) '${r.integer('Id')}',
        ],
      },
      plan: const FormPlan(note: 'Portainer keeps the login of each as a secret in the namespace'),
      onSubmit: (context, v) => kubeAction(
        context,
        system: system,
        env: env,
        id: 'registries:$name',
        label: 'Change the registries of $name',
        done: 'Saved',
        run: (client) async {
          final on = {for (final e in v['registries'] is List ? v['registries']! as List : const <Object?>[]) '$e'};
          await _openRegistries(client, env, name, on);
          return null;
        },
      ),
    );
  }
}

/// Which people and teams may use a namespace. Portainer keeps that in a
/// config map of the cluster.
class NamespaceAccess extends ConsumerWidget {
  const NamespaceAccess({super.key, required this.system, required this.env, required this.name});

  final String system;
  final Env env;
  final String name;

  static const _ns = 'portainer', _map = 'portainer-config', _key = 'NamespaceAccessPolicies';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kube(Kind.configMap.path(_ns, _map));
    final value = watchGet(ref, system, path);
    final missing = value.error is ServerException && (value.error! as ServerException).status == 404;
    if (!value.hasValue && !missing) {
      return Scaffold(
        appBar: AppBar(title: Text('Who may use $name')),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, path),
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
    }
    final mine = policiesOf(J.of(value.value)).obj(name);
    return FieldsFormScreen(
      system: system,
      title: 'Who may use $name',
      submit: 'Save',
      place: env.place,
      fields: const [
        FieldSpec('users', label: 'People', kind: FieldKind.list, format: 'user'),
        FieldSpec('teams', label: 'Teams', kind: FieldKind.list, format: 'team'),
      ],
      preset: {
        'users': mine.obj('UserAccessPolicies').raw.keys.toList(),
        'teams': mine.obj('TeamAccessPolicies').raw.keys.toList(),
      },
      plan: const FormPlan(
        note:
            'They may change everything in it. They also need access to the environment itself, and have to sign in '
            'again. Administrators may use every namespace',
      ),
      onSubmit: (context, v) => kubeAction(
        context,
        system: system,
        env: env,
        id: 'access:$name',
        label: 'Change who may use $name',
        done: 'Saved. They sign in again to notice',
        run: (client) async {
          J now;
          try {
            now = J.of(await client.get(path));
          } on ServerException catch (e) {
            if (e.status != 404) rethrow;
            now = const J({});
          }
          final all = {...policiesOf(now).raw};
          Map<String, Object?> people(String k) => {
            for (final id in v[k] is List ? v[k]! as List : const <Object?>[]) '$id': const {'RoleId': 0},
          };
          final had = J.of(all[name]);
          all[name] = {...had.raw, 'UserAccessPolicies': people('users'), 'TeamAccessPolicies': people('teams')};
          final body = {
            'apiVersion': 'v1',
            'kind': 'ConfigMap',
            ...now.raw,
            'metadata': {...now.obj('metadata').raw, 'name': _map, 'namespace': _ns},
            'data': {...now.obj('data').raw, _key: jsonEncode(all)},
          };
          // Portainer only notices a whole new one, not a change to a part.
          now.raw.isEmpty
              ? await client.post(env.kube(Kind.configMap.list(_ns)), body: body)
              : await client.put(path, body: body);
          return null;
        },
      ),
    );
  }

  /// Who may use which namespace, from Portainer's config map.
  static J policiesOf(J map) {
    try {
      return J.of(jsonDecode(map.obj('data').str(_key, '{}')));
    } on FormatException {
      return const J({});
    }
  }
}

/// Which ingress classes apps may use, in the cluster or one namespace.
class IngressClassesScreen extends ConsumerWidget {
  const IngressClassesScreen({super.key, required this.system, required this.env, this.namespace = ''});

  final String system;
  final Env env;
  final String namespace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo(namespace.isEmpty ? '/ingresscontrollers' : '/namespaces/$namespace/ingresscontrollers');
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(title: Text(namespace.isEmpty ? 'Ingress classes' : 'Ingress classes of $namespace')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = jList(data);
          return ListView(
            padding: pagePadding,
            children: [
              if (all.isEmpty)
                const NothingHere('No ingress controller', message: 'Install one first, for instance with Helm')
              else
                SwitchesPanel(
                  rows: [
                    for (final c in all)
                      SwitchRow(
                        c.str('Name'),
                        c.boolean('Availability'),
                        (on) => kubeAction(
                          context,
                          system: system,
                          env: env,
                          id: 'ingress-class:${c.str('Name')}',
                          label: on ? 'Allow ${c.str('Name')}' : 'Take ${c.str('Name')} away',
                          confirm: !on && c.boolean('Used')
                              ? 'Ingresses use it already. They keep working, but can’t be changed in Portainer'
                              : null,
                          confirmLabel: 'Take away',
                          done: 'Saved',
                          run: (client) async {
                            await client.put(
                              path,
                              body: [
                                for (final o in all) {...o.raw, if (o.str('Name') == c.str('Name')) 'Availability': on},
                              ],
                            );
                            return null;
                          },
                        ),
                        subtitle: dots([c.str('ClassName'), c.str('Type'), if (c.boolean('Used')) 'in use']),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
