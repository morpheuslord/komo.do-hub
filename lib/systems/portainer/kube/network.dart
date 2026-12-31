import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/widgets/status.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../proxmox/words.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'app_form.dart' show kubeName;
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

class ServicesList extends StatelessWidget {
  const ServicesList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/services'),
    query: const {'withApplications': true},
    what: 'services',
    kind: Kind.service,
    lost: 'Whatever is reached through them can’t be reached any more',
    row: (context, j) {
      final apps = j.objs('Applications').map((a) => a.str('Name')).toSet();
      final out = [
        for (final i in j.objs('IngressStatus')) i.str('IP', i.str('Host', i.str('Hostname'))),
      ].where((s) => s.isNotEmpty);
      return LinkRow(
        Kind.service.icon,
        j.str('Name'),
        () => openPage<void>(
          context,
          ObjectScreen(
            system: system,
            env: env,
            kind: Kind.service,
            namespace: j.str('Namespace'),
            name: j.str('Name'),
            lost: 'What is reached through it can’t be reached any more',
            about: serviceFacts,
          ),
        ),
        subtitle: dots([
          switch (j.str('Type')) {
            'NodePort' => 'on every node',
            'LoadBalancer' => out.isEmpty ? 'load balancer, no address yet' : out.join(', '),
            'ExternalName' => 'name for ${j.str('ExternalName')}',
            _ => 'inside the cluster',
          },
          if (apps.isEmpty) 'leads to no app' else 'to ${apps.join(', ')}',
        ]),
        trailing: j
            .objs('Ports')
            .map((p) => p.integer('NodePort') > 0 ? '${p.integer('NodePort')}' : '${p.integer('Port')}')
            .join(', '),
      );
    },
  );
}

List<Widget> serviceFacts(BuildContext context, J o) {
  final spec = o.obj('spec');
  return [
    const PageHeader('Reached at'),
    FactsPanel(
      [
        ('Kind', spec.str('type')),
        ('Address inside', spec.strs('clusterIPs').join(', ')),
        ('Name inside', '${o.obj('metadata').str('name')}.${o.obj('metadata').str('namespace')}'),
        (
          'Address outside',
          [
            for (final i in o.obj('status').obj('loadBalancer').objs('ingress')) i.str('ip', i.str('hostname')),
            ...spec.strs('externalIPs'),
          ].join(', '),
        ),
        ('Leads to pods with', spec.strMap('selector').entries.map((e) => '${e.key}=${e.value}').join(', ')),
      ],
      mono: const {'Address inside', 'Name inside', 'Address outside'},
    ),
    if (spec.objs('ports').isNotEmpty) ...[
      const PageHeader('Ports'),
      FactsPanel([
        for (final p in spec.objs('ports'))
          (
            '${p.integer('port')}/${p.str('protocol', 'TCP')}${p.str('name').isEmpty ? '' : ' ${p.str('name')}'}',
            dots([
              'to ${p.str('targetPort')} in the pod',
              if (p.integer('nodePort') > 0) 'on every node: ${p.integer('nodePort')}',
            ]),
          ),
      ]),
    ],
  ];
}

class IngressList extends StatelessWidget {
  const IngressList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/ingresses'),
    query: const {'withServices': true},
    what: 'ingresses',
    kind: Kind.ingress,
    lost: 'Their web addresses stop to work',
    addLabel: 'New ingress',
    add: (context) => openPage<void>(context, IngressForm(system: system, env: env)),
    row: (context, j) {
      final paths = j.objs('Paths');
      // Without its service an address answers with an error.
      final broken = paths.where((p) => !p.boolean('HasService', true)).length;
      return LinkRow(
        Ic.globe,
        j.str('Name'),
        () => openPage<void>(
          context,
          ObjectScreen(
            system: system,
            env: env,
            kind: Kind.ingress,
            namespace: j.str('Namespace'),
            name: j.str('Name'),
            lost: 'Its web addresses stop to work',
            about: ingressFacts,
            steps: (context, o) => [
              LinkRow(
                Ic.pencil,
                'Edit',
                () => openPage<void>(context, IngressForm(system: system, env: env, now: o)),
                subtitle: 'Hosts, paths, certificate and annotations',
              ),
            ],
          ),
        ),
        subtitle: dots([
          j.strs('Hosts').where((h) => h.isNotEmpty).join(', '),
          if (broken > 0) many(broken, 'path without its service', 'paths without their service'),
        ]),
        trailing: j.str('ClassName'),
        tone: broken > 0 ? Tone.warning : null,
      );
    },
  );
}

List<Widget> ingressFacts(BuildContext context, J o) {
  final spec = o.obj('spec');
  final safe = {for (final t in spec.objs('tls')) ...t.strs('hosts')};
  return [
    const PageHeader('Addresses'),
    FactsPanel([
      ('Class', spec.str('ingressClassName')),
      (
        'Answers at',
        [
          for (final i in o.obj('status').obj('loadBalancer').objs('ingress')) i.str('ip', i.str('hostname')),
        ].join(', '),
      ),
      for (final r in spec.objs('rules'))
        for (final p in r.obj('http').objs('paths'))
          (
            '${safe.contains(r.str('host')) ? 'https' : 'http'}://${r.str('host', '*')}${p.str('path', '/')}',
            'to ${backendWords(p.obj('backend'))}',
          ),
      if (spec.has('defaultBackend')) ('Everything else', 'to ${backendWords(spec.obj('defaultBackend'))}'),
    ]),
  ];
}

String backendWords(J b) {
  final s = b.obj('service');
  if (s.raw.isEmpty) return '${b.obj('resource').str('kind')} ${b.obj('resource').str('name')}'.trim();
  return '${s.str('name')}:${s.obj('port').str('number', s.obj('port').str('name'))}';
}

const pathSpec = FieldSpec(
  'path',
  kind: FieldKind.props,
  parts: [
    FieldSpec('host', label: 'Host', hint: 'shop.example.com', help: 'Every host when empty'),
    FieldSpec('path', label: 'Path', fallback: '/'),
    FieldSpec('service', label: 'Service', optional: false),
    FieldSpec('port', label: 'Its port', hint: '80', optional: false),
    FieldSpec(
      'type',
      label: 'What fits',
      kind: FieldKind.choice,
      options: ['Prefix', 'Exact', 'ImplementationSpecific'],
      optionLabels: {
        'Prefix': 'Everything below the path',
        'Exact': 'Only the path',
        'ImplementationSpecific': 'As the class decides',
      },
      fallback: 'Prefix',
    ),
  ],
);

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();

/// The rules of an ingress from the lines of the form, with the paths of a
/// host together.
List<Map<String, Object?>> rulesOf(List<Object?> lines) {
  final byHost = <String, List<Map<String, Object?>>>{};
  for (final raw in lines) {
    final p = parseProps('$raw', pathSpec.parts);
    if ((p['service'] ?? '').isEmpty) continue;
    final port = p['port'] ?? '80', n = int.tryParse(port);
    byHost.putIfAbsent(p['host'] ?? '', () => []).add({
      'path': (p['path'] ?? '').isEmpty ? '/' : p['path'],
      'pathType': p['type'] ?? 'Prefix',
      'backend': {
        'service': {
          'name': p['service'],
          'port': n == null ? {'name': port} : {'number': n},
        },
      },
    });
  }
  return [
    for (final e in byHost.entries)
      {
        if (e.key.isNotEmpty) 'host': e.key,
        'http': {'paths': e.value},
      },
  ];
}

/// Makes or changes an ingress.
class IngressForm extends ConsumerWidget {
  const IngressForm({super.key, required this.system, required this.env, this.now});

  final String system;
  final Env env;
  final J? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = now, meta = o?.obj('metadata') ?? const J({}), spec = o?.obj('spec') ?? const J({});
    final scope = ref.read(kubeScopeProvider((system, env.id))).namespace;
    final ns = o == null ? (scope.isEmpty ? 'default' : scope) : meta.str('namespace');
    final notes = {...meta.strMap('annotations')}..remove('kubectl.kubernetes.io/last-applied-configuration');
    return FieldsFormScreen(
      system: system,
      title: o == null ? 'New ingress' : meta.str('name'),
      submit: o == null ? 'Create' : 'Save',
      place: env.place,
      preset: {
        'namespace': ns,
        'name': meta.str('name'),
        'class': spec.str('ingressClassName'),
        'paths': [
          for (final r in spec.objs('rules'))
            for (final p in r.obj('http').objs('paths'))
              printProps({
                if (r.str('host').isNotEmpty) 'host': r.str('host'),
                'path': p.str('path', '/'),
                'service': p.obj('backend').obj('service').str('name'),
                'port': p
                    .obj('backend')
                    .obj('service')
                    .obj('port')
                    .str('number', p.obj('backend').obj('service').obj('port').str('name')),
                'type': p.str('pathType', 'Prefix'),
              }, pathSpec.parts),
        ],
        'tls': spec.objs('tls').map((t) => t.str('secretName')).firstOrNull ?? '',
        'notes': writePairs(notes),
      },
      fields: [
        FieldSpec('name', label: 'Name', optional: false, readOnly: o != null),
        FieldSpec('namespace', label: 'Namespace', format: 'kube-namespace', optional: false, readOnly: o != null),
        const FieldSpec(
          'class',
          label: 'Ingress class',
          format: 'kube-ingress-class',
          help: 'The usual one when empty',
        ),
        const FieldSpec('paths', label: 'Addresses', kind: FieldKind.list, item: pathSpec, optional: false),
        const FieldSpec(
          'tls',
          label: 'Secret with the certificate',
          format: 'kube-tls-secret',
          help: 'For all its hosts. Several are in the YAML',
        ),
        const FieldSpec(
          'notes',
          label: 'Annotations',
          multiline: true,
          hint: 'nginx.ingress.kubernetes.io/rewrite-target=/\$1',
        ),
      ],
      onSubmit: (context, v) async {
        final name = o == null ? _t(v, 'name') : meta.str('name'), to = o == null ? _t(v, 'namespace') : ns;
        if (o == null && !kubeName.hasMatch(name)) {
          throw const ClientException('A name starts with a small letter and has only small letters, digits and -');
        }
        final rules = rulesOf(v['paths'] is List ? v['paths']! as List : const []);
        if (rules.isEmpty) throw const ClientException('Give at least one address with its service');
        final hosts = [
          for (final r in rules)
            if (r['host'] != null) r['host'],
        ];
        final several = spec.objs('tls').length > 1;
        final next = <String, Object?>{
          'ingressClassName': _t(v, 'class').isEmpty ? null : _t(v, 'class'),
          'rules': rules,
          // More than one certificate doesn't fit the form, so they stay.
          if (!several)
            'tls': _t(v, 'tls').isEmpty
                ? null
                : [
                    {'hosts': hosts, 'secretName': _t(v, 'tls')},
                  ],
        };
        final marks = readPairs('${v['notes'] ?? ''}');
        return kubeAction(
          context,
          system: system,
          env: env,
          id: 'ingress:$to/$name',
          label: 'Save $name',
          done: 'Saved',
          run: (client) async {
            if (o == null) {
              next.removeWhere((_, x) => x == null);
              await client.post(
                env.kube(Kind.ingress.list(to)),
                body: {
                  'apiVersion': 'networking.k8s.io/v1',
                  'kind': 'Ingress',
                  'metadata': {'name': name, 'namespace': to, if (marks.isNotEmpty) 'annotations': marks},
                  'spec': next,
                },
              );
            } else {
              await kubePatch(client, env.kube(Kind.ingress.path(to, name)), {
                'metadata': {
                  'resourceVersion': meta.str('resourceVersion'),
                  'annotations': {for (final k in notes.keys) k: null, ...marks},
                },
                'spec': next,
              }, type: mergePatch);
            }
            return null;
          },
        );
      },
    );
  }
}
