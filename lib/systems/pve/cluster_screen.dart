import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/call_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'join_shell.dart';

/// The cluster a node belongs to: making one, joining one, and its nodes
/// with their votes and links.
class ClusterScreen extends ConsumerWidget {
  const ClusterScreen({super.key, required this.system});
  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final status = watchGet(ref, system, '/cluster/status');
    final join = watchGet(ref, system, '/cluster/config/join');
    final nodes = watchGet(ref, system, '/cluster/config/nodes');
    return Scaffold(
      appBar: AppBar(title: const Text('Cluster')),
      body: SystemBody(
        system: system,
        value: status,
        onRetry: () => refreshGet(ref, system, '/cluster/status'),
        builder: (context, data) {
          final rows = jList(data);
          final cluster = rows.where((j) => j.str('type') == 'cluster').firstOrNull;
          final info = J.of(join.value);
          return ListView(
            padding: pagePadding,
            children: [
              if (cluster == null) ...[
                const EmptyState(
                  icon: Ic.server,
                  title: 'This node stands alone',
                  message: 'Make a cluster here, or join one that runs on another node',
                ),
                FilledButton.icon(
                  onPressed: () => openPage<bool>(
                    context,
                    CallFormScreen(
                      system: system,
                      verb: 'POST',
                      path: '/cluster/config',
                      title: 'Create cluster',
                      submit: 'Create cluster',
                      plan: const FormPlan(
                        groups: [
                          FormGroup('Cluster', ['clustername', 'link[n]']),
                        ],
                        note: 'A cluster can’t be renamed or taken apart from here later',
                      ),
                      confirm: (_) =>
                          'This node becomes the first of a new cluster. Going back needs work in its shell',
                    ),
                  ),
                  icon: const Icon(Ic.plus, size: 16),
                  label: const Text('Create cluster'),
                ),
                const SizedBox(height: Space.x2),
                OutlinedButton.icon(
                  onPressed: () => openPage<void>(context, JoinClusterScreen(system: system)),
                  icon: const Icon(Ic.link, size: 16),
                  label: const Text('Join a cluster'),
                ),
              ] else ...[
                StatusLabel(
                  '',
                  text: flag(cluster, 'quorate') ? 'Has a majority' : 'No majority: changes are held back',
                  tone: flag(cluster, 'quorate') ? Tone.success : Tone.danger,
                ),
                const SizedBox(height: Space.x3),
                FactsPanel([
                  ('Name', cluster.str('name')),
                  ('Nodes', cluster.str('nodes')),
                  ('Settings version', cluster.str('version')),
                ]),
                PageHeader('Nodes'),
                for (final n
                    in jList(nodes.value).isEmpty ? rows.where((j) => j.str('type') == 'node') : jList(nodes.value))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: _node(context, access, n, rows),
                  ),
                if (info.raw.isNotEmpty) ...[
                  const PageHeader('Join information'),
                  Text(
                    'Another node needs this and the root password of this one to join',
                    style: context.text.bodySmall,
                  ),
                  const SizedBox(height: Space.x2),
                  OutlinedButton.icon(
                    onPressed: () => copyToClipboard(
                      context,
                      joinInformation(info),
                      what: 'Join information',
                      secret: true,
                      clearAfter: const Duration(minutes: 1),
                    ),
                    icon: const Icon(Ic.copy, size: 16),
                    label: const Text('Copy join information'),
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _node(BuildContext context, SystemAccess access, J n, List<J> rows) {
    final name = n.str('node', n.str('name'));
    final seen = rows.where((j) => j.str('type') == 'node' && j.str('name') == name).firstOrNull;
    final online = seen != null && flag(seen, 'online');
    return Panel(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x1, Space.x3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: context.text.titleSmall),
                const SizedBox(height: Space.x1),
                StatusLabel(
                  '',
                  text: online ? 'Online' : 'Can’t be reached',
                  tone: online ? Tone.success : Tone.danger,
                  dense: true,
                ),
                Text(
                  dots([
                    'ID ${n.str('nodeid')}',
                    if (n.str('quorum_votes').isNotEmpty) '${n.str('quorum_votes')} vote',
                    for (var i = 0; i < 8; i++)
                      if (n.str('ring${i}_addr').isNotEmpty) n.str('ring${i}_addr'),
                  ]),
                  style: context.text.labelSmall!.copyWith(color: context.palette.textMuted),
                ),
              ],
            ),
          ),
          if (!online && n.str('ring0_addr').isNotEmpty)
            IconButton(
              tooltip: 'Remove node',
              icon: const Icon(Ic.trash2, size: 18),
              onPressed: () => runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: '/cluster/config/nodes/${Uri.encodeComponent(name)}',
                label: 'Remove $name',
                confirm:
                    'Only remove a node that is off and will never start in this network again as it is. Remove its '
                    'replication jobs first',
                confirmLabel: 'Remove node',
                destructive: true,
                typeToConfirm: name,
              ),
            ),
        ],
      ),
    );
  }
}

/// The text another node reads to join, in the form Proxmox's own dialog
/// shows and takes.
String joinInformation(J info) {
  final preferred = info.str('preferred_node');
  final nodes = info.objs('nodelist');
  final node = nodes.where((n) => n.str('name') == preferred).firstOrNull ?? nodes.firstOrNull ?? const J({});
  final links = {
    for (var i = 0; i < 8; i++)
      if (node.str('ring${i}_addr').isNotEmpty) '$i': node.str('ring${i}_addr'),
  };
  return base64Encode(
    utf8.encode(
      jsonEncode({
        'ipAddress': node.str('pve_addr'),
        'fingerprint': node.str('pve_fp'),
        'peerLinks': links,
        'ring_addr': links.values.toList(),
        'totem': info['totem'],
      }),
    ),
  );
}

J readJoinInformation(String text) {
  final json = jsonDecode(utf8.decode(base64Decode(text.replaceAll(RegExp(r'\s'), ''))));
  final j = J.of(json);
  if (j.str('ipAddress').isEmpty || j.str('fingerprint').isEmpty) throw const FormatException('Not join information');
  return j;
}

/// The other node's address on each link that the join information names.
Map<int, String> joinLinks(J info) => {
  for (final e in info.obj('peerLinks').raw.entries)
    if (int.tryParse(e.key) case final n? when n >= 0 && n < 8) n: '${e.value}',
};

/// Joins this node to the cluster of another one. The information can come
/// from another saved connection, so nothing has to be copied.
class JoinClusterScreen extends ConsumerStatefulWidget {
  const JoinClusterScreen({super.key, required this.system});
  final String system;

  @override
  ConsumerState<JoinClusterScreen> createState() => _JoinClusterScreenState();
}

class _JoinClusterScreenState extends ConsumerState<JoinClusterScreen> {
  final _text = TextEditingController();
  J? _info;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _read(String text) {
    try {
      setState(() => _info = readJoinInformation(text));
    } catch (_) {
      setState(() => _info = null);
    }
  }

  Future<void> _from(String other) async {
    try {
      final client = await ref.read(systemClientProvider(other).future);
      _text.text = joinInformation(J.of(await client.get('/cluster/config/join')));
      _read(_text.text);
    } on SystemException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final s in ref.watch(systemsProvider).systems)
        if (s.type == 'pve' && s.id != widget.system) s,
    ];
    final info = _info;
    final node = JoiningNode.watch(ref, widget.system);
    final cluster = info?.obj('totem').str('cluster_name') ?? '';
    final host = info?.str('ipAddress') ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Join a cluster')),
      body: ListView(
        padding: pagePadding,
        children: [
          JoinRefusal(node),
          if (others.isNotEmpty) ...[
            Text('Take it from a node you have saved', style: context.text.labelMedium),
            const SizedBox(height: Space.x2),
            Wrap(
              spacing: Space.x2,
              children: [for (final o in others) ActionChip(label: Text(o.name), onPressed: () => _from(o.id))],
            ),
            const SizedBox(height: Space.x4),
          ],
          FormText(
            controller: _text,
            label: 'Join information',
            helper: 'Copied from the cluster page of a node that is in it',
            maxLines: 5,
            mono: true,
            onChanged: _read,
          ),
          if (info != null) ...[
            const SizedBox(height: Space.x4),
            FactsPanel([('Cluster', cluster), ('Node', host), ('Certificate', info.str('fingerprint'))]),
            if (node.cluster == null) ...[
              const PageHeader('If root there signs in with a second factor'),
              Text(
                'Continue can’t work then: Proxmox asks for the code only in a shell',
                style: context.text.bodyMedium,
              ),
              const SizedBox(height: Space.x3),
              if (joinCommand(host: host, fingerprint: info.str('fingerprint')) == null)
                const InlineNotice(
                  'The address or the certificate in this join information isn’t valid, so there is no command for it',
                  margin: EdgeInsets.zero,
                )
              else
                OutlinedButton.icon(
                  onPressed: node.canTry
                      ? () => openPage<void>(
                          context,
                          JoinShellScreen(
                            system: widget.system,
                            host: host,
                            fingerprint: info.str('fingerprint'),
                            cluster: cluster,
                            peers: joinLinks(info),
                          ),
                        )
                      : null,
                  icon: const Icon(Ic.squareTerminal, size: 16),
                  label: const Text('Join in the shell'),
                ),
            ],
          ],
        ],
      ),
      bottomNavigationBar: EditorBar(
        dirty: false,
        busy: false,
        status: 'Next: the root password of the other node',
        primaryLabel: 'Continue',
        onPrimary: info == null || node.cluster != null
            ? null
            : () => openPage<bool>(
                context,
                CallFormScreen(
                  system: widget.system,
                  verb: 'POST',
                  path: '/cluster/config/join',
                  title: 'Join $cluster',
                  submit: 'Join',
                  preset: {'hostname': host, 'fingerprint': info.str('fingerprint')},
                  plan: const FormPlan(
                    groups: [
                      FormGroup('Other node', ['hostname', 'password', 'fingerprint']),
                      FormGroup('This node', ['link[n]']),
                    ],
                  ),
                  destructive: true,
                  typeToConfirm: cluster,
                  confirm: (_) => joinWarning,
                ),
              ),
      ),
    );
  }
}
