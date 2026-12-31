import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/call_form_screen.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import '../proxmox/pickers.dart';
import '../ui/pages.dart';
import 'backups.dart' show freshIdProvider;

/// What a new VM is for, which decides sensible parts, like the choices of
/// the web page do.
class _System {
  const _System(this.label, this.type, this.detail, this.icon, {this.windows = false, this.modern = false});
  final String label;
  final String type;
  final String detail;
  final IconData icon;
  final bool windows;

  /// Wants UEFI and a TPM.
  final bool modern;
}

const _systems = [
  _System('Linux', 'l26', 'Any Linux of the last twenty years', Ic.terminal),
  _System(
    'Windows 11 or Server 2022 and later',
    'win11',
    'With UEFI and a TPM, as it asks for',
    Ic.appWindow,
    windows: true,
    modern: true,
  ),
  _System('Windows 10 or Server 2016 to 2019', 'win10', '', Ic.appWindow, windows: true),
  _System('An older Windows', 'win7', 'Change the exact version under Operating system', Ic.appWindow, windows: true),
  _System('Something else', 'other', 'BSD, OPNsense and the rest', Ic.box),
];

/// Asks what will run in the VM, then for its parts.
class CreateVmScreen extends ConsumerWidget {
  const CreateVmScreen({super.key, required this.system, required this.node});

  final String system;
  final String node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(freshIdProvider(system));
    return Scaffold(
      appBar: AppBar(title: const Text('New virtual machine')),
      body: id.isLoading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
          : ListView(
              padding: pagePadding,
              children: [
                const PageHeader('What will run in it?'),
                LinkPanel([
                  for (final s in _systems)
                    LinkRow(
                      s.icon,
                      s.label,
                      () => openPage<bool>(context, _form(s, id.value ?? '')).then((ok) {
                        if ((ok ?? false) && context.mounted) Navigator.of(context).pop(true);
                      }),
                      subtitle: s.detail.isEmpty ? null : s.detail,
                    ),
                ]),
              ],
            ),
    );
  }

  Widget _form(_System s, String id) {
    // Windows finds these without more drivers; Linux has the faster ones.
    final disk = s.windows ? 'sata0' : (s.type == 'l26' ? 'scsi0' : 'sata0');
    final card = s.type == 'l26' ? 'virtio' : 'e1000';
    return CallFormScreen(
      system: system,
      verb: 'POST',
      path: '/nodes/{node}/qemu',
      place: {'node': node},
      title:
          'New ${s.windows
                  ? 'Windows'
                  : s.label == 'Linux'
                  ? 'Linux'
                  : ''} VM'
              .replaceAll('  ', ' '),
      submit: 'Create',
      preset: {
        'vmid': id,
        'ostype': s.type,
        'scsihw': 'virtio-scsi-single',
        'cores': s.windows ? '2' : '1',
        'sockets': '1',
        'cpu': 'x86-64-v2-AES',
        'memory': s.modern ? '4096' : '2048',
        'net0': 'model=$card,bridge=vmbr0,firewall=1',
        'agent': 'enabled=1',
        if (s.modern) ...{'machine': 'q35', 'bios': 'ovmf'},
      },
      plan: FormPlan(
        note: s.windows
            ? 'The disk is on SATA, so Windows finds it without extra drivers. For more speed use SCSI, and put the VirtIO '
                  'driver disc in a second CD drive'
            : null,
        groups: [
          const FormGroup('About it', ['vmid', 'name', 'ostype', 'pool', 'tags', 'onboot', 'start']),
          FormGroup('Disc and disks', ['ide2', if (s.windows) 'ide0', disk]),
          const FormGroup('Processor and memory', ['sockets', 'cores', 'cpu', 'memory', 'balloon']),
          const FormGroup('Network', ['net0']),
          FormGroup('System', [
            'bios',
            if (s.modern) ...['efidisk0', 'tpmstate0'],
            'machine',
            'vga',
            'scsihw',
            'agent',
          ]),
          const FormGroup('Cloud-init', [
            'ciuser', 'cipassword', 'sshkeys', 'ipconfig0', 'nameserver', 'searchdomain', //
          ], open: false),
        ],
        hidden: const {
          'archive', 'force', 'unique', 'live-restore', 'storage', 'bwlimit', 'import-working-storage', 'cdrom', //
          'bootdisk', 'migrate_downtime', 'migrate_speed', 'digest', 'lock', 'vmstate', 'allow-identity-mismatch',
        },
        tweaks: {
          'ide2': (f) => f.copyWith(label: 'Installation disc', hint: 'Empty for none'),
          'ide0': (f) => f.copyWith(label: 'VirtIO driver disc'),
          'start': (f) => f.copyWith(label: 'Start it once it is made'),
          'sshkeys': (f) => f.copyWith(multiline: true, help: 'One key on each line'),
          'cipassword': (f) => f.copyWith(secret: true),
        },
        pickers: {
          disk: pickNewDisk('images'),
          'ide2': _disc,
          'ide0': _disc,
          'efidisk0': (scope) async => [
            for (final c in await pickNewDisk('images', size: '1')(scope))
              Choice('${c.value},efitype=4m,pre-enrolled-keys=1', label: c.label, detail: c.detail),
          ],
          'tpmstate0': (scope) async => [
            for (final c in await pickNewDisk('images', size: '1')(scope))
              Choice('${c.value},version=v2.0', label: c.label, detail: c.detail),
          ],
        },
      ),
      prepare: (v) => {
        ...v,
        if (v['sshkeys'] is String) 'sshkeys': Uri.encodeComponent((v['sshkeys']! as String).trim()),
        // The first start goes to the disc, later ones to the disk.
        if (v['boot'] == null && v[disk] != null && v['ide2'] != null) 'boot': 'order=$disk;ide2;net0',
      },
    );
  }

  static Future<List<Choice>> _disc(PickScope s) async => [
    for (final c in await pickVolume(const ['iso'])(s))
      Choice('${c.value},media=cdrom', label: c.label, detail: c.detail),
  ];
}

/// A new container from a template.
class CreateContainerScreen extends ConsumerWidget {
  const CreateContainerScreen({super.key, required this.system, required this.node, this.template});

  final String system;
  final String node;
  final String? template;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(freshIdProvider(system));
    if (id.isLoading) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
      );
    }
    return CallFormScreen(
      system: system,
      verb: 'POST',
      path: '/nodes/{node}/lxc',
      place: {'node': node},
      title: 'New container',
      submit: 'Create',
      preset: {
        'vmid': id.value ?? '',
        'ostemplate': ?template,
        'unprivileged': true,
        'features': 'nesting=1',
        'cores': '1',
        'memory': '512',
        'swap': '512',
        'net0': 'name=eth0,bridge=vmbr0,firewall=1,ip=dhcp,type=veth',
      },
      plan: FormPlan(
        note: 'Pick a template first. Storages have a page to download them',
        groups: const [
          FormGroup('About it', [
            'vmid',
            'hostname',
            'ostemplate',
            'password',
            'ssh-public-keys',
            'unprivileged',
            'pool',
            'tags',
            'onboot', //
            'start',
          ]),
          FormGroup('Disks', ['rootfs', 'mp[n]']),
          FormGroup('Processor and memory', ['cores', 'memory', 'swap', 'cpulimit', 'cpuunits']),
          FormGroup('Network', ['net0', 'searchdomain', 'nameserver']),
          FormGroup('Options', ['features'], open: false),
        ],
        hidden: const {
          'restore', 'force', 'unique', 'storage', 'bwlimit', 'ignore-unpack-errors', 'digest', 'lock', 'template', //
          'unused[n]', 'allow-identity-mismatch',
        },
        tweaks: {
          'password': (f) => f.copyWith(secret: true, label: 'Password for root', help: 'At least five characters'),
          'start': (f) => f.copyWith(label: 'Start it once it is made'),
          'ostemplate': (f) => f.copyWith(label: 'Template'),
          'ssh-public-keys': (f) => f.copyWith(multiline: true, help: 'One key on each line'),
          'unprivileged': (f) => f.copyWith(help: 'Safer: root inside is nobody outside. It can’t be changed later'),
          'features': (f) => f.copyWith(kind: FieldKind.props),
        },
        pickers: {
          'ostemplate': pickVolume(const ['vztmpl']),
          'rootfs': pickNewDisk('rootdir', size: '8'),
        },
      ),
    );
  }
}

/// Picks the node, when there are several, and makes a guest on it.
Future<void> createGuest(BuildContext context, String system, List<String> nodes, {required bool container}) async {
  if (nodes.isEmpty) return showMessage(context, 'No node is online');
  final node = nodes.length == 1
      ? nodes.first
      : await showModalBottomSheet<String>(
          context: context,
          useSafeArea: true,
          builder: (context) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: Space.x4),
            children: [
              const SectionHeader('On which node?'),
              for (final n in nodes)
                ListTile(
                  leading: const Icon(Ic.server, size: 18),
                  title: Text(n),
                  onTap: () => Navigator.of(context).pop(n),
                ),
            ],
          ),
        );
  if (node == null || !context.mounted) return;
  await openPage<bool>(
    context,
    container ? CreateContainerScreen(system: system, node: node) : CreateVmScreen(system: system, node: node),
  );
}
