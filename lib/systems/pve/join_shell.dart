import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/terminal/live_terminal.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../proxmox/consoles.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import '../ui/whereabouts.dart';

/// Joining a cluster whose root has a second factor. Proxmox asks for the
/// code only in a shell: the call that joins has no place for one.

/// Said before a node joins, whichever way.
const joinWarning =
    'Everything saved on this node about storages, users, firewall and jobs is replaced by the cluster’s. A node with '
    'guests can’t join. The app has to sign in anew afterwards, with the password and codes that the cluster knows';

/// Whether a join failed because the other node wanted a code.
bool asksForCode(String error) => error.contains('TFA-enabled login currently works only with a TTY');

/// The node that a join talked to, from its log.
String joinedHost(Iterable<String> log) {
  final said = RegExp("^Establishing API connection with host '([^']*)'");
  final host = log.map((l) => said.firstMatch(l)?[1]).nonNulls.firstOrNull ?? '';
  return isHost(host) ? host : '';
}

/// Whether [text] is an IP address or a host name and nothing else. It ends
/// up in a command that root runs, so what isn't plainly one is refused.
bool isHost(String text) {
  if (text.isEmpty || text.length > 253) return false;
  if (text.contains(':')) {
    return RegExp(r'^[0-9A-Fa-f:.]+$').hasMatch(text) &&
        InternetAddress.tryParse(text)?.type == InternetAddressType.IPv6;
  }
  if (RegExp(r'^[0-9.]+$').hasMatch(text)) {
    return RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(text) && InternetAddress.tryParse(text) != null;
  }
  const label = '[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?';
  return RegExp('^$label(\\.$label)*\$').hasMatch(text);
}

bool _isFingerprint(String text) => RegExp(r'^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$').hasMatch(text);

/// The command that joins the cluster of [host], or null when a part of it
/// isn't what it should be.
///
/// With the [fingerprint] the node trusts that certificate only. Without
/// one it shows the certificate's and asks.
String? joinCommand({required String host, String fingerprint = '', Map<int, String> links = const {}}) {
  final set = {
    for (final n in links.keys.toList()..sort())
      if (links[n]!.isNotEmpty) n: links[n]!,
  };
  if (!isHost(host) || (fingerprint.isNotEmpty && !_isFingerprint(fingerprint))) return null;
  if (set.entries.any((e) => e.key < 0 || e.key > 7 || !isHost(e.value))) return null;
  return [
    'pvecm add $host',
    for (final e in set.entries) '--link${e.key} ${e.value}',
    if (fingerprint.isNotEmpty) '--fingerprint ${fingerprint.toUpperCase()}',
  ].join(' ');
}

/// What the server says about a node that is to join a cluster.
class JoiningNode {
  const JoiningNode({this.name = '', this.cluster, this.guests = 0});

  /// Empty until it is known.
  final String name;

  /// The cluster it is in already.
  final String? cluster;

  /// Templates included. Only those that the account may see.
  final int guests;

  static JoiningNode watch(WidgetRef ref, String system) {
    final status = jList(watchGet(ref, system, '/cluster/status').value);
    final nodes = status.where((j) => j.str('type') == 'node');
    final here = nodes.where((j) => flag(j, 'local')).firstOrNull ?? (nodes.length == 1 ? nodes.first : null);
    if (here == null) return const JoiningNode();
    final cluster = status.where((j) => j.str('type') == 'cluster').firstOrNull;
    final guests = jList(
      watchGet(ref, system, '/cluster/resources').value,
    ).where((j) => const {'qemu', 'lxc'}.contains(j.str('type')) && j.str('node') == here.str('name'));
    return JoiningNode(name: here.str('name'), cluster: cluster?.str('name'), guests: guests.length);
  }

  bool get canTry => name.isNotEmpty && cluster == null;

  /// Why Proxmox would refuse, or null.
  String? get refusal => cluster != null
      ? '$name is in the cluster $cluster already'
      : guests > 0
      ? 'Proxmox refuses this join: $name has ${many(guests, 'guest')}, templates included. Back up or move '
            'them, and remove them from this node first'
      : null;
}

/// [JoiningNode.refusal] above a page, or nothing.
class JoinRefusal extends StatelessWidget {
  const JoinRefusal(this.node, {super.key});
  final JoiningNode node;

  @override
  Widget build(BuildContext context) => switch (node.refusal) {
    null => const SizedBox.shrink(),
    final String why => InlineNotice(
      why,
      tone: node.cluster != null ? NoticeTone.info : NoticeTone.warning,
      margin: const EdgeInsets.only(bottom: Space.x4),
    ),
  };
}

/// Said on a join that failed because the other node wanted a code, with the
/// way that works.
class JoinNeedsShell extends ConsumerWidget {
  const JoinNeedsShell({
    super.key,
    required this.system,
    required this.node,
    required this.host,
    required this.remote,
    required this.settled,
  });

  final String system;
  final String node;

  /// The other node, or empty when the log doesn't name it.
  final String host;

  /// The node belongs to a server that Datacenter Manager looks after.
  final bool remote;

  /// It is in a cluster now, so there is nothing to join.
  final bool settled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final here = settled || remote ? const JoiningNode() : JoiningNode.watch(ref, system);
    final offer = !settled && !remote && here.canTry && here.name == node;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          settled
              ? 'The other node asked for a second factor. Proxmox can take that code only in a shell, so this try failed'
              : 'Root on the other node signs in with a second factor. Proxmox can take that code only in a shell, so '
                    'a join from an app or from its web page fails',
          style: context.text.bodyMedium,
        ),
        if (remote && !settled) ...[
          const SizedBox(height: Space.x2),
          Text('Open the shell of $node and join with pvecm add there', style: context.text.bodyMedium),
        ],
        if (offer) ...[
          const SizedBox(height: Space.x3),
          JoinRefusal(here),
          OutlinedButton.icon(
            onPressed: () => openPage<void>(context, JoinShellScreen(system: system, host: host)),
            icon: const Icon(Ic.squareTerminal, size: 16),
            label: const Text('Join in the shell'),
          ),
        ],
      ],
    );
  }
}

/// Gets the command ready that joins a cluster, and opens the shell of this
/// node with it. The person runs it and types the password and the code
/// there: the app never sees them.
class JoinShellScreen extends ConsumerStatefulWidget {
  const JoinShellScreen({
    super.key,
    required this.system,
    required this.host,
    this.fingerprint = '',
    this.cluster = '',
    this.peers = const {},
  });

  final String system;

  /// A node of the cluster. Empty lets the person type it.
  final String host;
  final String fingerprint;
  final String cluster;

  /// The other node's address on each link of the cluster.
  final Map<int, String> peers;

  @override
  ConsumerState<JoinShellScreen> createState() => _JoinShellScreenState();
}

class _JoinShellScreenState extends ConsumerState<JoinShellScreen> {
  late final _host = TextEditingController(text: widget.host);
  late final _links = {
    for (final n in widget.peers.isEmpty ? const [0] : (widget.peers.keys.toList()..sort())) n: TextEditingController(),
  };

  @override
  void dispose() {
    _host.dispose();
    for (final c in _links.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _open(JoiningNode node, String command) async {
    final ok = await confirmAction(
      context,
      title: 'Join in the shell?',
      message: joinWarning,
      confirmLabel: 'Open the shell',
      destructive: true,
      typeToConfirm: widget.cluster.isEmpty ? node.name : widget.cluster,
      where: whereLine(context, widget.system),
    );
    if (!ok || !mounted) return;
    await openPage<void>(
      context,
      NodeShell(
        system: widget.system,
        title: node.name,
        base: '/nodes/${Uri.encodeComponent(node.name)}',
        ready: ReadyCommand(
          command,
          before: 'Sign in as root if the shell asks. Then put the command in',
          after:
              'Press Enter to run it. It asks for the root password of the other node, then for the code. The '
              'connection can drop at the end, when the node restarts its web server',
        ),
      ),
    );
    if (!mounted) return;
    unawaited(refreshGet(ref, widget.system, '/cluster/status'));
    unawaited(refreshGet(ref, widget.system, '/cluster/resources'));
  }

  @override
  Widget build(BuildContext context) {
    final node = JoiningNode.watch(ref, widget.system);
    final status = watchGet(ref, widget.system, '/cluster/status');
    final host = _host.text.trim();
    final command = joinCommand(
      host: host,
      fingerprint: widget.fingerprint,
      links: {for (final e in _links.entries) e.key: e.value.text.trim()},
    );
    String? problem(String? text) =>
        (text ?? '').trim().isEmpty || isHost(text!.trim()) ? null : 'Not an IP address or a host name';
    return Scaffold(
      appBar: AppBar(title: const Text('Join in the shell')),
      body: SystemBody(
        system: widget.system,
        value: status,
        onRetry: () => refreshGet(ref, widget.system, '/cluster/status'),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            JoinRefusal(node),
            Text(
              'For a cluster whose root signs in with a second factor. You run the command yourself and type the '
              'password and the code into the shell. Codes from an authenticator app, recovery keys and Yubico keys '
              'work there. Passkeys and security keys don’t',
              style: context.text.bodyMedium,
            ),
            const SizedBox(height: Space.x4),
            FactsPanel([
              ('This node', node.name),
              ('Cluster', widget.cluster),
              ('Other node', widget.host),
              ('Certificate', widget.fingerprint),
            ]),
            if (widget.host.isEmpty) ...[
              const SizedBox(height: Space.x4),
              FormText(
                controller: _host,
                label: 'Other node',
                helper: 'The address of a node that is in the cluster',
                mono: true,
                validator: problem,
                onChanged: (_) => setState(() {}),
              ),
            ],
            const PageHeader('Links'),
            for (final e in _links.entries) ...[
              FormText(
                controller: e.value,
                label: 'Address of this node on link ${e.key}',
                helper: (widget.peers[e.key] ?? '').isEmpty
                    ? 'Empty takes its main address'
                    : 'The other node has ${widget.peers[e.key]}. Empty takes the main address',
                mono: true,
                validator: problem,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: Space.x3),
            ],
            const PageHeader('Command'),
            Panel(
              child: Text(
                command ?? 'Fill in the addresses first',
                style: monoStyle(context, color: command == null ? context.palette.textMuted : null),
              ),
            ),
            if (widget.fingerprint.isEmpty) ...[
              const SizedBox(height: Space.x2),
              Text(
                'It shows the certificate of the other node and asks if it is the right one. Compare it with the '
                'fingerprint under Certificates there before you say yes',
                style: context.text.bodySmall,
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: EditorBar(
        dirty: false,
        busy: false,
        status: 'Nothing runs before you press Enter in the shell',
        primaryLabel: 'Open the shell',
        onPrimary: command == null || !node.canTry ? null : () => unawaited(_open(node, command)),
      ),
    );
  }
}
