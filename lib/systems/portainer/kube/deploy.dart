import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/widgets/feedback.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../forms/form_model.dart';
import '../../state/system_api.dart';
import '../../ui/pages.dart';
import '../../ui/text_editor_screen.dart';
import '../../ui/whereabouts.dart';
import '../models.dart';
import '../portainer_api.dart' show newUuid;
import '../templates.dart' show CustomTemplatesScreen;
import 'app_form.dart';
import 'helm.dart';
import 'kube.dart';

/// The ways to put an app into the cluster.
class NewAppScreen extends ConsumerWidget {
  const NewAppScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ns = ref.watch(kubeScopeProvider((system, env.id))).namespace;
    return Scaffold(
      appBar: AppBar(title: const Text('New app')),
      body: ListView(
        padding: pagePadding,
        children: [
          LinkPanel([
            LinkRow(
              Ic.listPlus,
              'Fill in a form',
              () => _then(context, AppFormScreen(system: system, env: env, namespace: ns)),
              subtitle: 'An image with its ports, settings and data',
            ),
            LinkRow(
              Ic.fileCode,
              'Paste YAML',
              () => deployYaml(context, system, env, namespace: ns),
              subtitle: 'One or more manifests of any kind',
            ),
            LinkRow(
              Ic.shipWheel,
              'Helm chart',
              () => openPage<void>(context, ChartsScreen(system: system, env: env)),
              subtitle: 'From a repository',
            ),
            LinkRow(
              Ic.gitBranch,
              'From git',
              () => _then(context, _GitForm(system: system, env: env, namespace: ns)),
              subtitle: 'A manifest kept in a repository',
            ),
            LinkRow(
              Ic.link2,
              'From an address',
              () => _then(context, _UrlForm(system: system, env: env, namespace: ns)),
              subtitle: 'A manifest on the web, which Portainer downloads',
            ),
            LinkRow(
              Ic.layoutTemplate,
              'Custom template',
              () => openPage<void>(context, CustomTemplatesScreen(system: system, env: env, swarm: false, kube: true)),
              subtitle: 'Manifests kept in Portainer',
            ),
          ]),
        ],
      ),
    );
  }
}

/// Goes back to the list of apps once one was made.
Future<void> _then(BuildContext context, Widget form) async {
  if (await openPage<Object?>(context, form) == true && context.mounted) Navigator.of(context).pop();
}

/// Deploys manifests after the cluster looked at them.
Future<void> deployYaml(
  BuildContext context,
  String system,
  Env env, {
  String namespace = '',
  String text = '',
  String name = '',
}) => openPage<void>(context, deployScreen(system, env, namespace: namespace, text: text, name: name));

Widget deployScreen(String system, Env env, {String namespace = '', String text = '', String name = ''}) =>
    TextEditorScreen(
      system: system,
      title: 'YAML for ${env.name}',
      action: 'Deploy',
      text: text,
      hint: 'apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: settings\ndata:\n  COLOR: blue',
      note: 'The cluster checks everything before the first object is made',
      onSave: (context, yaml) async {
        final where = await showDialog<(String, String)>(
          context: context,
          builder: (_) => _WhereDialog(namespace: namespace, name: name),
        );
        if (where == null || !context.mounted) return false;
        final (ns, stack) = where;
        return kubeAction(
          context,
          system: system,
          env: env,
          id: 'deploy:$stack',
          label: 'Deploy',
          done: 'Deployed',
          run: (client) async {
            final got = J.of(
              await client.post(
                env.kubeInfo('/manifests/dry_run'),
                body: {
                  'manifests': [yaml],
                  'namespace': ns,
                },
              ),
            );
            // What goes into a namespace that the text makes itself can't be
            // checked before.
            final makes = RegExp(r'^kind:\s*Namespace\s*$', multiLine: true).hasMatch(yaml);
            final bad = [
              for (final r in got.objs('results'))
                if (r.str('status') != 'pass' &&
                    !(makes && RegExp('namespaces? .*not found').hasMatch(r.str('message'))))
                  '${r.str('kind')} ${r.str('name')}: ${r.str('message')}'.trim(),
            ];
            if (bad.isNotEmpty) throw ClientException(bad.join('\n'));
            await client.send(
              'POST',
              '/stacks/create/kubernetes/string',
              query: {'endpointId': env.id},
              body: {'ComposeFormat': false, 'Namespace': ns, 'StackName': stack, 'StackFileContent': yaml},
              timeout: const Duration(minutes: 10),
            );
            return null;
          },
        );
      },
    );

class _WhereDialog extends StatefulWidget {
  const _WhereDialog({required this.namespace, required this.name});

  final String namespace;
  final String name;

  @override
  State<_WhereDialog> createState() => _WhereDialogState();
}

class _WhereDialogState extends State<_WhereDialog> {
  late final _ns = TextEditingController(text: widget.namespace), _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _ns.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Deploy'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _ns,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Namespace', helperText: 'Empty takes the one in the YAML'),
        ),
        TextField(
          controller: _name,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Stack', helperText: 'Groups what it makes. Can stay empty'),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      TextButton(
        onPressed: () => Navigator.of(context).pop((_ns.text.trim(), _name.text.trim())),
        child: const Text('Check and deploy'),
      ),
    ],
  );
}

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();

class _GitForm extends ConsumerWidget {
  const _GitForm({required this.system, required this.env, required this.namespace});

  final String system;
  final Env env;
  final String namespace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = watchAccess(ref, system).can('GET', '/gitops/sources');
    return FieldsFormScreen(
      system: system,
      title: 'App from git',
      submit: 'Deploy',
      typeKey: 'from',
      place: env.place,
      preset: {'from': 'url', 'namespace': namespace},
      fields: [
        const FieldSpec('name', label: 'Name', help: 'Groups what it makes'),
        const FieldSpec(
          'namespace',
          label: 'Namespace',
          format: 'kube-namespace',
          help: 'Empty takes the one in the YAML',
        ),
        if (sources)
          const FieldSpec(
            'from',
            label: 'Repository',
            kind: FieldKind.choice,
            optional: false,
            options: ['url', 'source'],
            optionLabels: {'url': 'By its address', 'source': 'One Portainer knows'},
          ),
        const FieldSpec('source', label: 'Source', format: 'source', types: ['source'], optional: false),
        const FieldSpec('url', label: 'Address', hint: 'https://github.com/team/app', types: ['url'], optional: false),
        const FieldSpec('user', label: 'User name', types: ['url'], help: 'Only for a private one'),
        const FieldSpec('password', label: 'Access token', types: ['url'], secret: true),
        const FieldSpec('skip', label: 'Skip the certificate check', kind: FieldKind.boolean, types: ['url']),
        const FieldSpec('ref', label: 'Branch or tag', hint: 'refs/heads/main'),
        const FieldSpec('file', label: 'Manifest', hint: 'deploy/app.yaml', optional: false),
        const FieldSpec('more', label: 'More files', kind: FieldKind.list),
        const FieldSpec(
          'webhook',
          label: 'Redeploy by webhook',
          kind: FieldKind.boolean,
          help: 'Portainer makes an address. Whoever calls it redeploys the app',
        ),
      ],
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/stacks/create/kubernetes/repository',
        values: {
          'endpointId': env.id,
          'StackName': _t(v, 'name'),
          'Namespace': _t(v, 'namespace'),
          'ComposeFormat': false,
          if (_t(v, 'from') == 'source')
            'SourceID': int.tryParse(_t(v, 'source')) ?? 0
          else ...{
            'RepositoryURL': _t(v, 'url'),
            'RepositoryAuthentication': _t(v, 'password').isNotEmpty,
            if (_t(v, 'password').isNotEmpty) ...{
              'RepositoryUsername': _t(v, 'user'),
              'RepositoryPassword': _t(v, 'password'),
            },
            'TLSSkipVerify': v['skip'] == true,
          },
          'RepositoryReferenceName': _t(v, 'ref'),
          'ManifestFile': _t(v, 'file'),
          'AdditionalFiles': v['more'] ?? const <String>[],
          if (v['webhook'] == true) 'AutoUpdate': {'Webhook': newUuid()},
        },
        label: 'Deploy ${_t(v, 'name')}',
        done: 'Deployed',
      ),
    );
  }
}

class _UrlForm extends StatelessWidget {
  const _UrlForm({required this.system, required this.env, required this.namespace});

  final String system;
  final Env env;
  final String namespace;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'App from an address',
    submit: 'Deploy',
    place: env.place,
    preset: {'namespace': namespace},
    fields: const [
      FieldSpec('url', label: 'Address of the manifest', hint: 'https://example.com/app.yaml', optional: false),
      FieldSpec('name', label: 'Name', help: 'Groups what it makes'),
      FieldSpec('namespace', label: 'Namespace', format: 'kube-namespace', help: 'Empty takes the one in the YAML'),
    ],
    plan: const FormPlan(note: 'Portainer downloads the file and deploys all of it. Only use an address you trust'),
    onSubmit: (context, v) async {
      if (!await confirmAction(
        context,
        title: 'Deploy what is there?',
        message: 'Whatever ${_t(v, 'url')} holds now runs in ${env.name}',
        confirmLabel: 'Deploy',
        where: whereLine(context, system),
      )) {
        return false;
      }
      if (!context.mounted) return false;
      return runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/stacks/create/kubernetes/url',
        values: {
          'endpointId': env.id,
          'StackName': _t(v, 'name'),
          'Namespace': _t(v, 'namespace'),
          'ComposeFormat': false,
          'ManifestURL': _t(v, 'url'),
        },
        label: 'Deploy ${_t(v, 'name')}',
        done: 'Deployed',
      );
    },
  );
}
