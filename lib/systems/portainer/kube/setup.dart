import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/json.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/forms.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../state/system_api.dart';
import '../../state/systems.dart';
import '../../ui/pages.dart';
import '../../ui/transfer.dart';
import '../models.dart';
import '../portainer_home.dart' show environmentsQuery;

/// What Portainer offers in a cluster.
class KubeSetupScreen extends ConsumerWidget {
  const KubeSetupScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  static const _class = FieldSpec(
    'class',
    kind: FieldKind.props,
    parts: [
      FieldSpec('name', label: 'Storage class', optional: false),
      FieldSpec('one', label: 'One node reads and writes', kind: FieldKind.boolean, fallback: true),
      FieldSpec('many', label: 'Many nodes read and write', kind: FieldKind.boolean),
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/endpoints/${env.id}');
    if (!value.hasValue) {
      return Scaffold(
        appBar: AppBar(title: const Text('Setup')),
        body: SystemBody(
          system: system,
          value: value,
          onRetry: () => refreshGet(ref, system, '/endpoints/${env.id}'),
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
    }
    final c = J.of(value.value).obj('Kubernetes').obj('Configuration');
    return FieldsFormScreen(
      system: system,
      title: 'Setup of ${env.name}',
      submit: 'Save',
      place: env.place,
      fields: const [
        FieldSpec(
          'metrics',
          label: 'Show what pods and nodes use',
          kind: FieldKind.boolean,
          help: 'Needs the metrics server',
        ),
        FieldSpec(
          'balancer',
          label: 'Apps may use a load balancer',
          kind: FieldKind.boolean,
          help: 'A cloud can charge for each',
        ),
        FieldSpec('perNamespace', label: 'Ingress classes are allowed for each namespace', kind: FieldKind.boolean),
        FieldSpec('none', label: 'Ingresses may name no class', kind: FieldKind.boolean),
        FieldSpec(
          'restrict',
          label: 'Only named people may use the namespace “default”',
          kind: FieldKind.boolean,
          help: 'Otherwise everyone with access to the environment may',
        ),
        FieldSpec('classes', label: 'Storage classes offered for apps', kind: FieldKind.list, item: _class),
      ],
      preset: {
        'metrics': c.boolean('UseServerMetrics'),
        'balancer': c.boolean('UseLoadBalancer'),
        'perNamespace': c.boolean('IngressAvailabilityPerNamespace'),
        'none': c.boolean('AllowNoneIngressClass'),
        'restrict': c.boolean('RestrictDefaultNamespace'),
        'classes': [
          for (final s in c.objs('StorageClasses'))
            printProps({
              'name': s.str('Name'),
              'one': s.strs('AccessModes').contains('RWO') ? '1' : '0',
              'many': s.strs('AccessModes').contains('RWX') ? '1' : '0',
            }, _class.parts),
        ],
      },
      onSubmit: (context, v) async {
        // Portainer replaces all of it, so it is read again right before.
        final client = await ref.read(systemClientProvider(system).future);
        final now = J.of(await client.get('/endpoints/${env.id}')).obj('Kubernetes');
        final had = {for (final s in now.obj('Configuration').objs('StorageClasses')) s.str('Name'): s};
        if (!context.mounted) return false;
        return runCall(
          context,
          system: system,
          verb: 'PUT',
          path: '/endpoints/${env.id}',
          values: {
            'Kubernetes': {
              ...now.raw,
              'Configuration': {
                ...now.obj('Configuration').raw,
                'UseServerMetrics': v['metrics'] == true,
                'UseLoadBalancer': v['balancer'] == true,
                'IngressAvailabilityPerNamespace': v['perNamespace'] == true,
                'AllowNoneIngressClass': v['none'] == true,
                'RestrictDefaultNamespace': v['restrict'] == true,
                'StorageClasses': [
                  for (final raw in v['classes'] is List ? v['classes']! as List : const <Object?>[])
                    if (parseProps('$raw', _class.parts) case final p when (p['name'] ?? '').isNotEmpty)
                      {
                        ...?had[p['name']]?.raw,
                        'Name': p['name'],
                        'AccessModes': [
                          // One is needed for each class.
                          if (p['one'] != '0' || p['many'] != '1') 'RWO',
                          if (p['many'] == '1') 'RWX',
                        ],
                      },
                ],
              },
            },
          },
          label: 'Save the setup',
          done: 'Saved',
        );
      },
    );
  }
}

/// Gives the login for `kubectl` on another machine.
class KubeconfigScreen extends ConsumerStatefulWidget {
  const KubeconfigScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  ConsumerState<KubeconfigScreen> createState() => _KubeconfigScreenState();
}

class _KubeconfigScreenState extends ConsumerState<KubeconfigScreen> {
  late final _on = {widget.env.id};

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env;
    final life = J.of(watchGet(ref, system, '/settings/public').value).str('KubeconfigExpiry');
    final others = [
      for (final j in jList(watchGet(ref, system, '/endpoints', environmentsQuery).value))
        if (Env(j).isKube) Env(j),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('kubeconfig')),
      body: ListView(
        padding: pagePadding,
        children: [
          Text(
            'With this file, kubectl on any computer works in ${_on.length == 1 ? env.name : 'these clusters'} as you, '
            'through Portainer. Whoever has it can do what you may do'
            '${life.isEmpty || life == '0' ? ', and it never ends by itself' : '. It works for $life'}.',
            style: context.text.bodyMedium,
          ),
          if (others.length > 1) ...[
            const PageHeader('Clusters in it'),
            SwitchesPanel(
              rows: [
                for (final e in others)
                  SwitchRow(e.name, _on.contains(e.id), (on) => setState(() => on ? _on.add(e.id) : _on.remove(e.id))),
              ],
            ),
          ],
          const SizedBox(height: Space.x4),
          FilledButton(
            onPressed: _on.isEmpty
                ? null
                : () => downloadTo(
                    context,
                    system: system,
                    path: '/kubernetes/config',
                    query: {
                      'ids': jsonEncode([..._on]),
                    },
                    headers: const {'accept': 'text/yaml'},
                    name: _on.length > 1
                        ? 'kubeconfig.yaml'
                        : 'kubeconfig-${env.name.replaceAll(RegExp('[^A-Za-z0-9_-]+'), '-')}.yaml',
                  ),
            child: const Text('Save it to this phone'),
          ),
        ],
      ),
    );
  }
}
