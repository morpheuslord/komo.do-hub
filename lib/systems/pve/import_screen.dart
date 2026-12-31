import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../forms/api_schema.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/pickers.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'backups.dart' show freshIdProvider;
import 'guest_config.dart';
import 'models.dart';

/// Makes a VM from an OVA, an OVF or a VM of an ESXi server, or puts a bare
/// disk image into a VM that exists.
class ImportScreen extends ConsumerWidget {
  const ImportScreen({
    super.key,
    required this.system,
    required this.node,
    required this.storage,
    required this.volume,
  });

  final String system;
  final String node;
  final String storage;
  final String volume;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      RegExp(r'\.(ova|ovf|vmx)$').hasMatch(volume) ? _guest(context, ref) : _disk(context, ref);

  Widget _disk(BuildContext context, WidgetRef ref) {
    final guests = [
      for (final g in ClusterResources(watchGet(ref, system, '/cluster/resources').value).guestsOn(node))
        if (g.isVm && !g.template) g,
    ];
    return FieldsFormScreen(
      system: system,
      title: 'Import into a VM',
      submit: 'Import',
      place: {'node': node},
      fields: [
        FieldSpec(
          'vmid',
          kind: FieldKind.choice,
          label: 'VM',
          optional: false,
          options: [for (final g in guests) '${g.vmid}'],
          optionLabels: {for (final g in guests) '${g.vmid}': '${g.vmid} ${g.name}'},
        ),
        const FieldSpec(
          'bus',
          kind: FieldKind.choice,
          label: 'Bus',
          optional: false,
          options: ['scsi', 'virtio', 'sata', 'ide'],
        ),
        const FieldSpec('storage', label: 'Storage', optional: false),
      ],
      preset: const {'bus': 'scsi'},
      plan: FormPlan(
        note: 'The image is copied into a new disk of the VM. The image itself stays',
        pickers: {'storage': pickStorage('images')},
      ),
      onSubmit: (context, v) async {
        final guest = guests.firstWhere((g) => '${g.vmid}' == v['vmid']);
        final client = await ref.read(systemClientProvider(system).future);
        final used = {for (final r in readPending(await client.get('${guest.path}/pending'))) r.key};
        var n = 0;
        while (used.contains('${v['bus']}$n')) {
          n++;
        }
        if (!context.mounted) return false;
        return runCall(
          context,
          system: system,
          verb: 'POST',
          path: '${guest.path}/config',
          label: 'Import into ${guest.name}',
          values: {'${v['bus']}$n': '${v['storage']}:0,import-from=$volume'},
        );
      },
    );
  }

  Widget _guest(BuildContext context, WidgetRef ref) {
    final path = '/nodes/$node/storage/${Uri.encodeComponent(storage)}/import-metadata';
    final value = watchGet(ref, system, path, {'volume': volume});
    final id = ref.watch(freshIdProvider(system));
    final access = watchAccess(ref, system);
    if (!value.hasValue || id.isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Import a VM')),
        body: SystemBody(
          system: system,
          value: value,
          loading: const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
          onRetry: () => refreshGet(ref, system, path, {'volume': volume}),
          builder: (_, _) => const SizedBox.shrink(),
        ),
      );
    }
    final meta = J.of(value.value), args = meta.obj('create-args').raw;
    final disks = meta.obj('disks').raw, nets = meta.obj('net').raw;
    final esxi = meta.str('source') == 'esxi';
    final method =
        access.schema?.method('POST', '/nodes/{node}/qemu') ??
        const ApiMethod(verb: 'POST', path: '', help: '', fields: []);
    const own = {'vmid', 'name', 'sockets', 'cores', 'memory', 'cpu', 'ostype', 'pool', 'bios', 'machine', 'scsihw'};
    final warnings = [for (final w in meta.objs('warnings')) _warning(w)];
    return FieldsFormScreen(
      system: system,
      title: 'Import ${args['name'] ?? 'a VM'}',
      submit: 'Import',
      place: {'node': node},
      preset: {
        'vmid': id.value ?? '',
        for (final e in args.entries)
          if (own.contains(e.key)) e.key: e.value,
        '@bridge': 'vmbr0',
        for (final d in disks.keys) '@use-$d': true,
      },
      fields: [
        for (final f in method.fields)
          if (own.contains(f.name)) f,
        const FieldSpec('@storage', label: 'Storage for its disks', optional: false),
        for (final d in disks.entries)
          FieldSpec('@use-${d.key}', kind: FieldKind.boolean, label: 'Take ${d.key}', help: _file(d.value)),
        if (nets.isNotEmpty) const FieldSpec('@bridge', label: 'Bridge for its network cards', format: 'pve-bridge-id'),
        const FieldSpec('@unique', kind: FieldKind.boolean, label: 'New MAC addresses'),
        if (volume.endsWith('.ova'))
          const FieldSpec('import-working-storage', label: 'Storage to unpack on', help: 'Empty for the one it is on'),
        if (esxi)
          const FieldSpec(
            'live-restore',
            kind: FieldKind.boolean,
            label: 'Start while it copies',
            help: 'If the copy fails, what the new VM wrote meanwhile is lost',
          ),
      ],
      plan: FormPlan(
        note: [if (esxi) 'Shut the VM down on the other server first.', ...warnings].join('\n'),
        groups: [
          const FormGroup('About it', ['vmid', 'name', 'pool', 'ostype']),
          FormGroup('Where it goes', [
            '@storage',
            for (final d in disks.keys) '@use-$d',
            if (nets.isNotEmpty) '@bridge',
            '@unique',
          ]),
          const FormGroup('Processor and memory', ['sockets', 'cores', 'cpu', 'memory']),
        ],
        pickers: {'@storage': pickStorage('images'), 'import-working-storage': pickStorage('images')},
      ),
      onSubmit: (context, v) {
        final values = <String, Object?>{
          for (final e in args.entries)
            if (!own.contains(e.key)) e.key: e.value,
          for (final e in v.entries)
            if (!e.key.startsWith('@')) e.key: e.value,
          for (final d in disks.entries)
            if (v['@use-${d.key}'] == true) d.key: '${v['@storage']}:0,import-from=${_file(d.value)}',
          for (final n in nets.entries)
            n.key: printProps({
              for (final e in J.of(n.value).raw.entries)
                if (v['@unique'] != true || e.key != 'macaddr') e.key: '${e.value}',
              'bridge': '${v['@bridge'] ?? 'vmbr0'}',
              'firewall': '1',
            }, const []),
          if ('${v['bios']}' == 'ovmf') 'efidisk0': '${v['@storage']}:1,efitype=4m',
        };
        return runCall(
          context,
          system: system,
          verb: 'POST',
          path: '/nodes/$node/qemu',
          label: 'Import ${v['name'] ?? v['vmid']}',
          values: values,
        );
      },
    );
  }

  /// A disk is a volume, or more about it.
  static String _file(Object? v) => v is Map ? '${v['volid'] ?? v['file'] ?? v.values.first}' : '$v';

  static String _warning(J w) => switch (w.str('type')) {
    'cdrom-image-ignored' => 'Its CD image is left out (${w.str('key')}).',
    'efi-state-lost' => 'Its UEFI settings are lost, so it can need a boot entry again.',
    'guest-is-running' => 'It is running. Shut it down first, or the copy is broken.',
    'nvme-unsupported' => 'Its NVMe disk becomes a SCSI disk.',
    'ova-needs-extracting' => 'The OVA is unpacked first, which needs room for all its disks.',
    'ovmf-with-lsi-unsupported' => 'UEFI can’t start from an LSI controller. Pick another SCSI controller.',
    'serial-port-socket-only' => 'Its serial port becomes one for the terminal (${w.str('key')}).',
    final t => dots([t.replaceAll('-', ' '), w.str('key'), w.str('value')]),
  };
}
