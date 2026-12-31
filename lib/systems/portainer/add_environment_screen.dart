import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_actions.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'models.dart';
import 'portainer_api.dart' show newUuid;

const _ways = {
  'agent': 'Portainer agent on the host',
  'edge': 'Edge agent that calls in by itself',
  'api': 'Docker’s own API',
  'socket': 'Docker on Portainer’s own machine',
  'azure': 'Azure container instances',
};

/// Adds a Docker, Swarm, Podman or Kubernetes host to Portainer.
class AddEnvironmentScreen extends ConsumerWidget {
  const AddEnvironmentScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(systemProfileProvider(system));
    final version = J.of(watchGet(ref, system, '/system/status').value).str('Version');
    final secret = J.of(watchGet(ref, system, '/settings').value).str('AgentSecret');
    return FieldsFormScreen(
      system: system,
      title: 'Add an environment',
      submit: 'Add',
      typeKey: 'way',
      preset: {'way': 'agent', 'portainer': '${profile?.address ?? ''}'},
      fields: [
        const FieldSpec('Name', label: 'Name', optional: false),
        const FieldSpec(
          'way',
          label: 'How Portainer reaches it',
          kind: FieldKind.choice,
          optional: false,
          options: ['agent', 'edge', 'api', 'socket', 'azure'],
          optionLabels: _ways,
        ),
        const FieldSpec(
          'agentUrl',
          label: 'Address of the agent',
          hint: '192.168.1.10:9001',
          help: 'Commands at the top starts one there',
          types: ['agent'],
          optional: false,
        ),
        const FieldSpec(
          'apiUrl',
          label: 'Address of the API',
          hint: '192.168.1.10:2376',
          types: ['api'],
          optional: false,
        ),
        const FieldSpec('tls', label: 'Encrypted (TLS)', kind: FieldKind.boolean, types: ['api'], fallback: true),
        const FieldSpec(
          'ca',
          label: 'CA certificate',
          multiline: true,
          types: ['api'],
          help: 'As text. Without it the certificate isn’t checked',
        ),
        const FieldSpec('cert', label: 'Own certificate', multiline: true, types: ['api']),
        const FieldSpec('key', label: 'Its key', multiline: true, secret: true, types: ['api']),
        const FieldSpec(
          'socket',
          label: 'Socket',
          hint: 'unix:///var/run/docker.sock',
          help: 'It has to be mounted into Portainer’s container',
          types: ['socket'],
        ),
        const FieldSpec(
          'portainer',
          label: 'Portainer’s address, as the host sees it',
          types: ['edge'],
          optional: false,
        ),
        const FieldSpec(
          'checkin',
          label: 'Calls in every so many seconds',
          kind: FieldKind.integer,
          types: ['edge'],
          help: 'The setting of Portainer when empty',
        ),
        const FieldSpec('app', label: 'Application ID', types: ['azure'], optional: false),
        const FieldSpec('tenant', label: 'Tenant ID', types: ['azure'], optional: false),
        const FieldSpec('azureKey', label: 'Key', types: ['azure'], secret: true, optional: false),
        const FieldSpec('podman', label: 'It is Podman', kind: FieldKind.boolean, types: ['agent', 'edge', 'socket']),
        const FieldSpec('public', label: 'Public address', help: 'Where people reach published ports'),
        const FieldSpec('group', label: 'Group', format: 'environment-group'),
        const FieldSpec('tags', label: 'Tags', kind: FieldKind.list, format: 'tag'),
      ],
      plan: const FormPlan(note: 'For an agent, start it on the host first: Commands has what to run'),
      actions: [
        TextButton(
          onPressed: () => openPage<void>(context, _AgentCommands(version: version, secret: secret)),
          child: const Text('Commands'),
        ),
      ],
      onSubmit: (context, v) async {
        String t(String k) => '${v[k] ?? ''}'.trim();
        final way = t('way');
        String url(String text) => text.contains('://') ? text : 'tcp://$text';
        J made = const J({});
        final fields = <String, String>{
          'Name': t('Name'),
          'GroupID': t('group').isEmpty ? '1' : t('group'),
          'TagIds': jsonEncode([
            for (final e in v['tags'] is List ? v['tags']! as List : const <Object?>[]) int.tryParse('$e') ?? 0,
          ]),
          if (t('public').isNotEmpty) 'PublicURL': t('public'),
          if (v['podman'] == true) 'ContainerEngine': 'podman',
          ...switch (way) {
            'agent' => {
              'EndpointCreationType': '2',
              'URL': url(t('agentUrl')),
              'TLS': 'true',
              'TLSSkipVerify': 'true',
              'TLSSkipClientVerify': 'true',
            },
            'edge' => {
              'EndpointCreationType': '4',
              'URL': t('portainer'),
              if (t('checkin').isNotEmpty) 'EdgeCheckinInterval': t('checkin'),
            },
            'api' => {
              'EndpointCreationType': '1',
              'URL': url(t('apiUrl')),
              'TLS': '${v['tls'] != false}',
              if (v['tls'] != false) ...{
                'TLSSkipVerify': '${t('ca').isEmpty}',
                'TLSSkipClientVerify': '${t('cert').isEmpty}',
              },
            },
            'azure' => {
              'EndpointCreationType': '3',
              'AzureApplicationID': t('app'),
              'AzureTenantID': t('tenant'),
              'AzureAuthenticationKey': t('azureKey'),
            },
            _ => {'EndpointCreationType': '1', if (t('socket').isNotEmpty) 'URL': t('socket')},
          },
        };
        final ok = await runSystemAction(
          context,
          SystemAction(
            system: system,
            id: 'environment:${t('Name')}',
            label: 'Add ${t('Name')}',
            done: '${t('Name')} is there',
            run: (client) async {
              made = J.of(
                await client.sendForm(
                  '/endpoints',
                  fields,
                  files: {
                    if (way == 'api' && v['tls'] != false) ...{
                      if (t('ca').isNotEmpty) 'TLSCACertFile': ('ca.pem', utf8.encode('${t('ca')}\n')),
                      if (t('cert').isNotEmpty) ...{
                        'TLSCertFile': ('cert.pem', utf8.encode('${t('cert')}\n')),
                        'TLSKeyFile': ('key.pem', utf8.encode('${t('key')}\n')),
                      },
                    },
                  },
                  timeout: const Duration(seconds: 60),
                ),
              );
              return null;
            },
          ),
        );
        if (ok && way == 'edge' && context.mounted) {
          await openPage<void>(context, EdgeCommandScreen(system: system, env: Env(made)));
        }
        return ok;
      },
    );
  }
}

/// What starts an agent, to copy.
class _AgentCommands extends StatelessWidget {
  const _AgentCommands({required this.version, required this.secret});

  final String version;

  /// What the agents of this Portainer are started with.
  final String secret;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Start an agent')),
    body: ListView(
      padding: pagePadding,
      children: [
        for (final (name, command) in [
          ('Docker', agentCommand(version, secret)),
          ('Docker Swarm', swarmAgentCommand(version, secret)),
          ('Podman', podmanAgentCommand(version, secret)),
          ('Kubernetes', kubeAgentCommand(version)),
        ]) ...[
          PageHeader(
            name,
            trailing: TextButton.icon(
              onPressed: () => copyToClipboard(
                context,
                command,
                what: 'Command',
                secret: secret.isNotEmpty,
                clearAfter: secret.isEmpty ? null : const Duration(minutes: 1),
              ),
              icon: const Icon(Ic.copy, size: 16),
              label: const Text('Copy'),
            ),
          ),
          Panel(
            child: SelectableText(
              secret.isEmpty ? command : command.replaceAll(_word(secret), "-e AGENT_SECRET='••••' "),
              style: monoStyle(context, size: 12),
            ),
          ),
        ],
      ],
    ),
  );
}

String _image(String version) => 'portainer/agent:${version.isEmpty ? 'latest' : version}';

/// The word an agent wants from every Portainer that talks to it, where one
/// is set.
String _word(String secret) => secret.isEmpty ? '' : "-e AGENT_SECRET='${secret.replaceAll("'", r"'\''")}' ";

/// What starts the agent on a Docker host.
String agentCommand(String version, [String secret = '']) =>
    'docker run -d -p 9001:9001 --name portainer_agent --restart=always '
    '-v /var/run/docker.sock:/var/run/docker.sock '
    '-v /var/lib/docker/volumes:/var/lib/docker/volumes '
    '-v /:/host ${_word(secret)}${_image(version)}';

/// What starts the agent on every machine of a swarm, on a manager.
String swarmAgentCommand(String version, [String secret = '']) =>
    'docker network create --driver overlay portainer_agent_network && '
    'docker service create --name portainer_agent --network portainer_agent_network '
    '-p 9001:9001/tcp --mode global --constraint "node.platform.os == linux" '
    '--mount type=bind,src=//var/run/docker.sock,dst=/var/run/docker.sock '
    '--mount type=bind,src=//var/lib/docker/volumes,dst=/var/lib/docker/volumes '
    '--mount type=bind,src=//,dst=/host ${_word(secret)}${_image(version)}';

String podmanAgentCommand(String version, [String secret = '']) =>
    'sudo podman run -d -p 9001:9001 --name portainer_agent --restart=always --privileged '
    '-v /run/podman/podman.sock:/var/run/docker.sock '
    '-v /var/lib/containers/storage/volumes:/var/lib/docker/volumes '
    '-v /:/host ${_word(secret)}docker.io/${_image(version)}';

/// What starts the agent in a cluster.
String kubeAgentCommand(String version) {
  final parts = version.split('.');
  final branch = parts.length < 2 ? 'ce-lts' : 'ce${parts[0]}-${parts[1]}';
  return 'kubectl apply -f https://downloads.portainer.io/$branch/portainer-agent-k8s-lb.yaml';
}

/// How the agent of an edge environment is started on its host.
class EdgeCommandScreen extends ConsumerWidget {
  const EdgeCommandScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  static final _ids = <int, String>{};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = J.of(watchGet(ref, system, '/system/status').value).str('Version');
    final secret = J.of(watchGet(ref, system, '/settings').value).str('AgentSecret');
    final key = env.j.str('EdgeKey');
    // One for each agent, whichever the person keeps.
    final id = _ids.putIfAbsent(env.id, newUuid);
    String variables(String flag) => [
      '$flag EDGE=1',
      '$flag EDGE_ID=$id',
      '$flag EDGE_KEY=$key',
      '$flag EDGE_INSECURE_POLL=1',
      if (secret.isNotEmpty) '$flag AGENT_SECRET=$secret',
    ].join(' ');
    final commands = <(String, String)>[
      (
        'Docker',
        'docker run -d --name portainer_edge_agent --restart=always '
            '-v /var/run/docker.sock:/var/run/docker.sock -v /var/lib/docker/volumes:/var/lib/docker/volumes '
            '-v /:/host -v portainer_agent_data:/data ${variables('-e')} ${_image(version)}',
      ),
      (
        'Docker Swarm',
        'docker network create --driver overlay portainer_agent_network && '
            'docker service create --name portainer_edge_agent --network portainer_agent_network '
            '${variables('-e')} -e AGENT_CLUSTER_ADDR=tasks.portainer_edge_agent --mode global '
            '--constraint "node.platform.os == linux" '
            '--mount type=bind,src=/var/run/docker.sock,dst=/var/run/docker.sock '
            '--mount type=bind,src=/var/lib/docker/volumes,dst=/var/lib/docker/volumes '
            '--mount type=bind,src=/,dst=/host --mount type=volume,src=portainer_agent_data,dst=/data '
            '${_image(version)}',
      ),
      (
        'Podman',
        'sudo podman run -d --name portainer_edge_agent --restart=always --privileged '
            '-v /run/podman/podman.sock:/var/run/docker.sock '
            '-v /var/lib/containers/storage/volumes:/var/lib/docker/volumes -v /:/host '
            '-v portainer_agent_data:/data ${variables('-e')} -e PODMAN=1 docker.io/${_image(version)}',
      ),
      (
        'Kubernetes',
        'curl https://downloads.portainer.io/${kubeAgentCommand(version).split('/')[3]}/portainer-edge-agent-setup.sh '
            '| bash -s -- "$id" "$key" "1" "$secret" ""',
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text('Start the agent of ${env.name}')),
      body: ListView(
        padding: pagePadding,
        children: [
          Text(
            'Run one of these on the host. It calls Portainer by itself then, so the host needs no open port. '
            'The command holds the key of this environment: keep it to yourself.',
            style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary),
          ),
          if (key.isEmpty)
            const InlineNotice('Portainer didn’t give the key. Open this page again from the environment'),
          const SizedBox(height: Space.x4),
          LinkPanel([
            for (final (name, command) in commands)
              LinkRow(
                Ic.copy,
                'Copy the command for $name',
                () => copyToClipboard(
                  context,
                  command,
                  what: 'Command',
                  secret: true,
                  clearAfter: const Duration(minutes: 1),
                ),
              ),
          ]),
          const SizedBox(height: Space.x4),
          Text(
            'It skips the check of Portainer’s certificate, which a self-signed one needs. With a trusted one, set '
            'EDGE_INSECURE_POLL to 0.',
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }
}
