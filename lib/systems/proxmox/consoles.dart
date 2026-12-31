import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/files/device_files.dart';
import '../../core/files/text_file.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/terminal/live_terminal.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../console/screen_view.dart';
import '../forms/field_spec.dart';
import '../pve/agent_screen.dart';
import '../pve/models.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/session_access.dart';
import 'proxmox_client.dart';
import 'termproxy.dart';

/// The shell of a node, of Backup Server or of Datacenter Manager. [base]
/// is where its console is, like `/nodes/pve`.
class NodeShell extends ConsumerWidget {
  const NodeShell({
    super.key,
    required this.system,
    required this.title,
    required this.base,
    this.cmd,
    this.remote = false,
    this.person = false,
    this.ready,
  });

  final String system;
  final String title;
  final String base;

  /// `upgrade` or `ceph_install`: a program instead of a shell.
  final String? cmd;
  final bool remote;

  /// Signs in as the person rather than with the app's token, for which a
  /// node doesn't ask root for a password again.
  final bool person;

  /// Offered above the shell, for the person to put in and run.
  final ReadyCommand? ready;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(systemClientProvider(system)).value;
    final token = c?.credentials.hasToken ?? false;
    final needsPerson = cmd != null || (c is ProxmoxClient && c.kind == ProxmoxProduct.pdm);
    Future<TerminalPipe> open(ProxmoxClient client) =>
        TermproxyPipe.open(client, base, body: {'cmd': ?cmd}, remote: remote);
    return LiveTerminalScreen(
      title: title,
      subtitle: switch (cmd) {
        'upgrade' => 'Installing updates',
        null => 'Shell',
        _ => 'Installer',
      },
      ready: ready,
      hint: cmd == null && token && !person && !needsPerson
          ? 'With a token the server asks for a Linux user and password. Under More you can open it as yourself'
          : null,
      menu: [
        if (cmd == null && token && !person && !needsPerson)
          (
            Ic.userRound,
            'Open it as yourself',
            (context) => Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) =>
                    NodeShell(system: system, title: title, base: base, remote: remote, person: true, ready: ready),
              ),
            ),
          ),
      ],
      connect: () async {
        if (token && (person || needsPerson)) {
          final pipe = await withSession<TerminalPipe>(
            context,
            system,
            why: cmd != null
                ? 'Only root@pam in person may install things, not a token'
                : 'This shell opens for a person who signed in, not for the token the app uses',
            run: (client) => open(client as ProxmoxClient),
          );
          if (pipe == null) throw const ClientException('Nobody signed in');
          return pipe;
        }
        return open(await ref.read(systemClientProvider(system).future) as ProxmoxClient);
      },
    );
  }
}

Widget nodeShell(String system, String node) =>
    NodeShell(system: system, title: node, base: '/nodes/${Uri.encodeComponent(node)}');

Widget upgradeShell(String system, String node) =>
    NodeShell(system: system, title: node, base: '/nodes/${Uri.encodeComponent(node)}', cmd: 'upgrade');

/// The best way into a guest: the screen of a VM, the terminal of a
/// container.
Widget guestConsole(String system, Guest g) =>
    g.isVm ? GuestScreenPage(system: system, guest: g) : guestTerminal(system, g);

Widget guestTerminal(String system, Guest g) => GuestTerminalPage(system: system, guest: g);

/// The terminal of a container, or the serial port of a VM, after a look at
/// whether there is one.
class GuestTerminalPage extends ConsumerWidget {
  const GuestTerminalPage({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = guest;
    final config = watchGet(ref, system, '${g.path}/config', const {'current': 1});
    if (!config.hasValue) {
      return Scaffold(
        appBar: AppBar(title: Text(g.name)),
        body: SystemBody(
          system: system,
          value: config,
          loading: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
          onRetry: () => refreshGet(ref, system, '${g.path}/config', const {'current': 1}),
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
    }
    final c = J.of(config.value);
    Future<TerminalPipe> connect([String? serial]) async => TermproxyPipe.open(
      await ref.read(systemClientProvider(system).future) as ProxmoxClient,
      g.path,
      body: {'serial': ?serial},
    );
    if (!g.isVm) {
      final mode = c.str('cmode', 'tty'),
          program = c.str('entrypoint').isNotEmpty && c.str('entrypoint') != '/sbin/init';
      return LiveTerminalScreen(
        title: g.name,
        subtitle: 'Container ${g.vmid}',
        connect: connect,
        hint: program && mode == 'console'
            ? 'You see the program’s own output. For a shell, set the console mode to shell under Options'
            : null,
        quiet: program && mode != 'shell'
            ? 'This container runs a program and has no login. Set the console mode to shell under Options, then restart it'
            : 'Press Enter. If nothing comes, set the console mode to shell under Options, then restart it',
      );
    }
    final ports = [
      for (var i = 0; i < 4; i++)
        if (c.str('serial$i') == 'socket') 'serial$i',
    ];
    if (ports.isEmpty) return _NoSerial(system: system, guest: g);
    return LiveTerminalScreen(
      title: g.name,
      subtitle: FieldSpec.words(ports.first),
      fits: false,
      connect: () => connect(ports.length == 1 ? null : ports.first),
      menu: [
        for (final p in ports.skip(1))
          (
            Ic.cable,
            'Open ${FieldSpec.words(p).toLowerCase()}',
            (context) => openPage<void>(
              context,
              LiveTerminalScreen(title: g.name, subtitle: FieldSpec.words(p), fits: false, connect: () => connect(p)),
            ),
          ),
        (
          Ic.monitor,
          'Open the screen',
          (context) => openPage<void>(context, GuestScreenPage(system: system, guest: g)),
        ),
      ],
      quiet:
          'Connected, but nothing answers. Press Enter. If that stays silent, turn on a login for the serial port inside the '
          'VM: systemctl enable --now serial-getty@ttyS0.service',
    );
  }
}

class _NoSerial extends ConsumerWidget {
  const _NoSerial({required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = guest, access = watchAccess(ref, system);
    final waits = jList(
      watchGet(ref, system, '${g.path}/pending').value,
    ).any((j) => j.str('key').startsWith('serial') && j.has('pending'));
    final may = access.can('PUT', '/nodes/{node}/qemu/{vmid}/config', {'node': g.node, 'vmid': '${g.vmid}'});
    return Scaffold(
      appBar: AppBar(title: Text(g.name)),
      body: EmptyState(
        icon: Ic.squareTerminal,
        title: waits ? 'The serial port waits for a restart' : 'No serial port',
        message: waits
            ? 'Shut ${g.name} down and start it again. A reboot from inside isn’t enough'
            : 'A terminal needs a serial port in the VM. The screen works without one, and the guest agent can run commands',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (!waits && may)
              FilledButton(
                onPressed: () => runCall(
                  context,
                  system: system,
                  verb: 'PUT',
                  path: '${g.path}/config',
                  values: const {'serial0': 'socket'},
                  label: 'Add a serial port',
                  confirm:
                      'It works after a full stop and start. Inside a Linux VM, also run: systemctl enable --now '
                      'serial-getty@ttyS0.service',
                ),
                child: const Text('Add one'),
              ),
            OutlinedButton(
              onPressed: () => openPage<void>(context, GuestScreenPage(system: system, guest: g)),
              child: const Text('Open the screen'),
            ),
            OutlinedButton(
              onPressed: () => openPage<void>(context, CommandScreen(system: system, guest: g)),
              child: const Text('Run a command'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The screen of a VM.
class GuestScreenPage extends ConsumerWidget {
  const GuestScreenPage({super.key, required this.system, required this.guest});

  final String system;
  final Guest guest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = guest;
    final status = J.of(watchGet(ref, system, '${g.path}/status/current').value);
    final vga = J.of(watchGet(ref, system, '${g.path}/config', const {'current': 1}).value).str('vga');
    if (vga == 'none') {
      return Scaffold(
        appBar: AppBar(title: Text(g.name)),
        body: EmptyState(
          icon: Ic.monitorOff,
          title: 'This VM has no display',
          message: 'It was taken out under Hardware',
          action: FilledButton(
            onPressed: () => openPage<void>(context, guestTerminal(system, g)),
            child: const Text('Open the terminal'),
          ),
        ),
      );
    }
    return MachineScreenPage(
      title: g.name,
      hint: vga.startsWith('serial') ? 'This VM shows its screen as text. The terminal is easier to read' : null,
      connect: (onDone) async => openVnc(await ref.read(systemClientProvider(system).future), g.path, onDone),
      menu: [
        (Ic.squareTerminal, 'Open the terminal', (context) => openPage<void>(context, guestTerminal(system, g))),
        (Ic.bot, 'Run a command', (context) => openPage<void>(context, CommandScreen(system: system, guest: g))),
        if (status.integer('spice') == 1) (Ic.download, 'Save a SPICE file', (context) => _spice(context, ref)),
      ],
    );
  }

  /// A file that an app like aSPICE opens. It works for half a minute.
  Future<void> _spice(BuildContext context, WidgetRef ref) async {
    try {
      final client = await ref.read(systemClientProvider(system).future);
      final j = J.of(await client.post('${guest.path}/spiceproxy', body: {'proxy': client.profile.address.host}));
      final text = [
        '[virt-viewer]',
        for (final e in j.raw.entries) '${e.key}=${'${e.value}'.replaceAll('\n', r'\n')}',
      ].join('\n');
      final name = await DeviceFiles.save('${guest.name}.vv', Stream.value(utf8.encode('$text\n')));
      if (name != null && context.mounted) showMessage(context, 'Saved $name. Open it within 30 seconds');
    } on SystemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
    } on TextFileException catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }
}
