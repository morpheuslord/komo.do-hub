import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/values.dart';
import '../forms/api_schema.dart';
import '../forms/call_form_screen.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../forms/system_form.dart';
import '../proxmox/pickers.dart';
import '../proxmox/proxmox_client.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'models.dart';

/// The part of a guest's settings a tab shows.
enum ConfigPart { hardware, cloudInit, network, options }

final _bus = RegExp(r'^(ide|sata|scsi|virtio)\d+$');
final _numbered = RegExp(r'^(.*?)(\d+)$');

const _vmHardware = [
  'memory', 'balloon', 'shares', 'allow-ksm', 'sockets', 'cores', 'cpu', 'vcpus', 'cpulimit', 'cpuunits', //
  'affinity', 'numa', 'arch', 'bios', 'vga', 'machine', 'scsihw',
];
const _vmDevices = [
  'scsi', 'virtio', 'sata', 'ide', 'net', 'efidisk', 'tpmstate', 'usb', 'hostpci', 'serial', 'parallel', 'audio', //
  'rng', 'virtiofs', 'numa', 'unused', 'vmstate',
];
const _cloud = [
  'ciuser', 'cipassword', 'sshkeys', 'searchdomain', 'nameserver', 'ciupgrade', 'ipconfig', 'cicustom', 'citype', //
];
const _ctHardware = ['memory', 'swap', 'cores', 'cpulimit', 'cpuunits', 'rootfs', 'mp', 'dev', 'unused'];
const _ctNetwork = ['net', 'hostname', 'searchdomain', 'nameserver'];

/// Shown elsewhere or not a setting.
const _elsewhere = {'digest', 'description', 'lock', 'parent', 'snaptime', 'meta', 'tags', 'template', 'name', 'vmid'};

String _base(String key) => _numbered.firstMatch(key)?[1] ?? key;

/// One setting of a guest with the change that waits for its next start.
class ConfigRow {
  const ConfigRow(this.key, this.value, this.pending, {this.removing = false});
  final String key;
  final String value;

  /// The value after the next start, or null when nothing waits.
  final String? pending;
  final bool removing;

  String get now => pending ?? value;
  bool get waits => pending != null || removing;
}

List<ConfigRow> readPending(Object? data) => [
  for (final j in jList(data))
    ConfigRow(
      j.str('key'),
      j.str('value'),
      j.has('pending') ? j.str('pending') : null,
      removing: j.integer('delete') > 0,
    ),
];

/// The settings of a guest, each to tap and change.
class GuestConfig extends ConsumerWidget {
  const GuestConfig({super.key, required this.system, required this.guest, required this.parts});

  final String system;
  final Guest guest;
  final List<ConfigPart> parts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '${guest.path}/pending';
    final value = watchGet(ref, system, path);
    final access = watchAccess(ref, system);
    final method = access.schema?.method('PUT', '/nodes/{node}/${guest.kind}/{vmid}/config');
    return SystemBody(
      system: system,
      value: value,
      onRetry: () => refreshGet(ref, system, path),
      builder: (context, data) {
        final rows = {for (final r in readPending(data)) r.key: r};
        final place = {'node': guest.node, 'vmid': '${guest.vmid}'};
        final may = method != null && access.rights.allows(method, place);
        final edit = GuestEditor(system: system, guest: guest, rows: rows, method: method, may: may);
        final waiting = rows.values.where((r) => r.waits).toList();
        return RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path),
          child: ListView(
            padding: pagePadding,
            children: [
              if (waiting.isNotEmpty)
                InlineNotice(
                  'Some changes wait until ${guest.name} is shut down and started again, or rebooted from the app. A '
                  'reboot from inside doesn’t apply them',
                  tone: NoticeTone.info,
                  margin: const EdgeInsets.only(bottom: Space.x3),
                  action: !may
                      ? null
                      : TextButton(
                          onPressed: () => runCall(
                            context,
                            system: system,
                            verb: 'PUT',
                            path: '${guest.path}/config',
                            label: 'Drop the waiting changes',
                            confirm: waiting.map((r) => FieldSpec.words(r.key)).join(', '),
                            values: {'revert': waiting.map((r) => r.key).join(',')},
                          ),
                          child: const Text('Drop'),
                        ),
                ),
              for (final part in parts) ..._part(context, part, edit),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _part(BuildContext context, ConfigPart part, GuestEditor e) => switch (part) {
    ConfigPart.hardware =>
      guest.isVm
          ? [
              _panel(
                context,
                e,
                _vmHardware,
                always: const {'memory', 'cores', 'sockets', 'cpu', 'bios', 'vga', 'machine', 'scsihw'},
              ),
              const PageHeader('Devices'),
              _panel(context, e, _vmDevices, byBase: true),
              _AddButton(e, guest.isVm ? vmDevices : ctDevices),
            ]
          : [
              _panel(context, e, _ctHardware.take(5).toList(), always: const {'memory', 'swap', 'cores'}),
              const PageHeader('Disks and devices'),
              _panel(context, e, _ctHardware.skip(5).toList(), byBase: true),
              _AddButton(e, ctDevices.where((d) => d.base != 'net').toList()),
            ],
    ConfigPart.cloudInit => [
      const PageHeader('Cloud-init'),
      _panel(
        context,
        e,
        _cloud,
        byBase: true,
        always: {
          ..._cloud.where((k) => k != 'ipconfig' && k != 'cicustom'),
          for (final k in e.rows.keys)
            if (_base(k) == 'net' && k != 'net') 'ipconfig${k.substring(3)}',
        },
      ),
    ],
    ConfigPart.network => [
      _panel(context, e, _ctNetwork, byBase: true, always: const {'hostname', 'searchdomain', 'nameserver'}),
      _AddButton(e, ctDevices.where((d) => d.base == 'net').toList()),
    ],
    ConfigPart.options => [
      _panel(context, e, e.optionKeys, always: e.optionKeys.toSet()),
      const PageHeader('Rarely changed'),
      _panel(context, e, e.rareKeys, always: e.rareKeys.toSet()),
    ],
  };

  /// The settings [names] stand for, in that order. With [byBase], `net`
  /// stands for net0, net1 and so on. [always] show even when unset.
  Widget _panel(
    BuildContext context,
    GuestEditor e,
    List<String> names, {
    bool byBase = false,
    Set<String> always = const {},
  }) {
    int number(String k) => int.tryParse(_numbered.firstMatch(k)?[2] ?? '') ?? 0;
    final keys = <String>[
      for (final n in names)
        if (byBase && !e.rows.containsKey(n))
          ...{
            ...[
              for (final k in e.rows.keys)
                if (_base(k) == n && k != n) k,
            ],
            ...always.where((k) => _base(k) == n || k == n),
          }.toList()..sort((a, b) => number(a) - number(b))
        else if (e.rows.containsKey(n) || always.contains(n))
          n,
    ];
    // A setting this version of the server doesn't know isn't offered.
    final shown = [
      for (final k in keys)
        if (e.rows.containsKey(k) || e.method?.field(k) != null) k,
    ];
    if (shown.isEmpty) return Text('Nothing yet', style: context.text.bodySmall);
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, k) in shown.indexed) ...[if (i > 0) const Divider(indent: Space.x4), _ConfigTile(e, k)],
        ],
      ),
    );
  }
}

class _ConfigTile extends StatelessWidget {
  const _ConfigTile(this.e, this.name);
  final GuestEditor e;
  final String name;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, row = e.rows[name];
    final value = row == null || row.value.isEmpty ? null : e.show(name, row.value);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.x4),
      title: Text(e.label(name), style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value ?? e.fallback(name),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: (e.isText(name) ? context.text.bodyMedium! : monoStyle(context, size: 12.5)).copyWith(
              color: value == null ? p.textMuted : p.textPrimary,
            ),
          ),
          if (row != null && row.waits)
            Text(
              row.removing ? 'Will be removed at the next start' : 'Next start: ${e.show(name, row.pending!)}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall!.copyWith(color: p.tones.warning),
            ),
        ],
      ),
      trailing: e.may ? Icon(Ic.chevronRight, size: 18, color: p.textMuted) : null,
      onTap: e.may ? () => e.open(context, name) : null,
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton(this.e, this.devices);
  final GuestEditor e;
  final List<NewDevice> devices;

  @override
  Widget build(BuildContext context) => !e.may
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: Space.x3),
          child: OutlinedButton.icon(
            onPressed: () async {
              final offered = [
                for (final d in devices)
                  if (d.offered(e)) d,
              ];
              final i = offered.length == 1
                  ? 0
                  : int.tryParse(
                      (await pickChoices(
                            context,
                            title: 'Add to ${e.guest.name}',
                            choices: [
                              for (final (i, d) in offered.indexed) Choice('$i', label: d.label, detail: d.detail),
                            ],
                          ))?.firstOrNull ??
                          '',
                    );
              if (i != null && context.mounted) await offered[i].add(context, e);
            },
            icon: const Icon(Ic.plus, size: 16),
            label: Text(devices.length == 1 ? 'Add ${devices.first.label.toLowerCase()}' : 'Add'),
          ),
        );
}

/// Changes one setting of a guest at a time, with a form that knows it.
class GuestEditor {
  const GuestEditor({
    required this.system,
    required this.guest,
    required this.rows,
    required this.method,
    required this.may,
  });

  final String system;
  final Guest guest;
  final Map<String, ConfigRow> rows;
  final ApiMethod? method;
  final bool may;

  Place get place => {'node': guest.node, 'vmid': '${guest.vmid}', 'kind': guest.kind};
  String get configPath => '${guest.path}/config';

  String? valueOf(String key) {
    final r = rows[key];
    return r == null || r.removing ? null : r.now;
  }

  List<String> keysOf(String base) => [
    for (final k in rows.keys)
      if (_base(k) == base && k != base) k,
  ];

  /// The first of `scsi0`, `scsi1` and so on that is free.
  String free(String base, {int from = 0}) {
    for (var i = from; ; i++) {
      if (!rows.containsKey('$base$i')) return '$base$i';
    }
  }

  static const _first = [
    'name', 'onboot', 'startup', 'ostype', 'boot', 'agent', 'protection', 'hotplug', 'acpi', 'tablet', 'kvm', //
    'localtime', 'vmstatestorage', 'cmode', 'console', 'tty', 'features', 'timezone', 'entrypoint', 'env', 'hookscript',
  ];

  List<String> get optionKeys => [
    for (final k in _first)
      if (method?.field(k) != null) k,
  ];

  /// What has no place anywhere else.
  List<String> get rareKeys {
    final used = {
      ...(guest.isVm ? [..._vmHardware, ..._vmDevices, ..._cloud] : [..._ctHardware, ..._ctNetwork]),
    };
    const actions = {
      'node', 'delete', 'revert', 'skiplock', 'force', 'background_delay', 'import-working-storage', 'cdrom', //
      'bootdisk', 'keephugepages', 'migrate_downtime', 'migrate_speed', 'template', 'unprivileged', 'ostype',
    };
    return [
      for (final f in method?.fields ?? const <FieldSpec>[])
        if (!f.indexed &&
            !used.contains(f.name) &&
            !_elsewhere.contains(f.name) &&
            !actions.contains(f.name) &&
            !_first.contains(f.name))
          f.name,
    ];
  }

  FieldSpec? specOf(String key) => method?.field(key);

  String label(String key) {
    final m = _numbered.firstMatch(key);
    final spec = specOf(key);
    if (spec != null && spec.indexed) return '${_words(spec.base)} ${m![2]}';
    return switch (key) {
      'vmstate' => 'Saved memory',
      'name' => 'Name',
      _ => spec?.title ?? (m == null ? FieldSpec.words(key) : '${_words(m[1]!)} ${m[2]}'),
    };
  }

  static String _words(String base) => FieldSpec.words(base);

  bool isText(String key) => const {
    'memory', 'swap', 'balloon', 'cores', 'sockets', 'onboot', 'protection', 'bios', 'numa', 'ostype', 'tablet', //
    'acpi', 'kvm', 'freeze', 'localtime', 'console', 'ciupgrade', 'allow-ksm',
  }.contains(key);

  String fallback(String key) {
    final spec = specOf(key);
    if (key == 'cores' && !guest.isVm) return 'All of the node';
    if (key == 'startup') return 'Any order';
    final f = spec?.fallback;
    if (f == null) return 'Not set';
    if (key == 'memory' || key == 'swap') return '${show(key, '$f')}, by default';
    if (spec!.kind == FieldKind.boolean) return '$f' == '1' ? 'Yes, by default' : 'No, by default';
    final shown = spec.optionLabels['$f'] ?? '$f';
    return '$shown, by default';
  }

  String show(String key, String value) {
    switch (key) {
      case 'agent':
        final on = parseProps(value, const [FieldSpec('enabled', defaultKey: true)])['enabled'];
        if (value == '0' || value == '1') return on == '1' ? 'On' : 'Off';
      case 'memory' || 'swap' || 'balloon':
        final n = int.tryParse(parseProps(value, const [FieldSpec('current', defaultKey: true)])['current'] ?? value);
        if (n == null) return value;
        return n % 1024 == 0 && n > 0 ? '${n ~/ 1024} GiB' : '$n MiB';
      case 'sshkeys':
        return _keysText(value);
      case 'env':
        // Only the names: a value can be a password.
        return value.split('\u0000').map((l) => l.split('=').first).where((n) => n.isNotEmpty).join(', ');
      case 'boot':
        final order = parseProps(value, const [])['order'];
        if (order != null) return order.isEmpty ? 'Nothing' : order.replaceAll(';', ', then ');
    }
    return showValue(key, value, specOf(key));
  }

  static String _keysText(String v) {
    try {
      return Uri.decodeComponent(v).trim();
    } on ArgumentError {
      return v;
    }
  }

  bool isDisc(String key) => _bus.hasMatch(key) && (valueOf(key) ?? '').contains('media=cdrom');
  bool isCloudDrive(String key) => _bus.hasMatch(key) && RegExp('cloudinit').hasMatch(valueOf(key) ?? '');
  bool isDisk(String key) =>
      (guest.isVm ? _bus.hasMatch(key) && !isDisc(key) : key == 'rootfs' || _base(key) == 'mp') && !isCloudDrive(key);

  /// Sends one or more settings. Disks go through a task on the server, so
  /// a slow storage doesn't end the request.
  Future<bool> save(
    BuildContext context,
    Map<String, Object?> values, {
    String? label,
    String? confirm,
    bool destructive = false,
    String? typed,
  }) {
    final disks =
        guest.isVm &&
        values.keys.any((k) => _bus.hasMatch(k) || k == 'delete' || k.contains('disk') || k.contains('tpm'));
    return runCall(
      context,
      system: system,
      verb: disks ? 'POST' : 'PUT',
      path: configPath,
      label: label ?? 'Change ${guest.name}',
      values: {...values, if (disks) 'background_delay': 5},
      confirm: confirm,
      destructive: destructive,
      typeToConfirm: typed,
      done: 'Saved',
    );
  }

  /// What can be done with one setting: at once when there is only one
  /// thing, or from a list.
  Future<void> open(BuildContext context, String key) async {
    final steps = _steps(key);
    if (steps.isEmpty) return;
    if (steps.length == 1) return steps.first.$3(context);
    final picked = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x2),
              child: Text(label(key), style: context.text.titleLarge),
            ),
            if (valueOf(key) != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x2),
                child: Text(show(key, valueOf(key)!), style: monoStyle(context, size: 12)),
              ),
            for (final (i, (icon, text, _, danger)) in steps.indexed)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: Space.x5),
                leading: Icon(icon, size: 18, color: danger ? context.palette.tones.danger : null),
                minLeadingWidth: 18,
                title: Text(text, style: danger ? TextStyle(color: context.palette.tones.danger) : null),
                onTap: () => Navigator.of(context).pop(i),
              ),
            const SizedBox(height: Space.x4),
          ],
        ),
      ),
    );
    if (picked != null && context.mounted) await steps[picked].$3(context);
  }

  List<(IconData, String, Future<void> Function(BuildContext), bool danger)> _steps(String key) {
    final row = rows[key], value = valueOf(key), base = _base(key);
    final set = value != null && value.isNotEmpty;
    final spec = specOf(key);
    final disk = set && isDisk(key), disc = set && isDisc(key), unused = base == 'unused';
    return [
      if (unused)
        (Ic.plug, 'Attach', (c) => _attach(c, key), false)
      else if (disc)
        (Ic.disc3, 'Change disc', (c) => _changeDisc(c, key), false)
      else if (key != 'vmstate' && spec != null && !isCloudDrive(key))
        (Ic.pencil, 'Edit', (c) => edit(c, key), false),
      if (disk) ...[
        (Ic.maximize, 'Grow', (c) => _resize(c, key), false),
        (Ic.arrowRightLeft, 'Move to another storage', (c) => _move(c, key), false),
        if (key != 'rootfs') (Ic.userRoundCog, 'Give to another guest', (c) => _reassign(c, key), false),
      ],
      if (unused) (Ic.arrowRightLeft, 'Move to another storage', (c) => _move(c, key), false),
      if (key == 'efidisk0' && set && value.contains('pre-enrolled-keys=1') && !value.contains('ms-cert=2023'))
        (
          Ic.shieldCheck,
          'Add the 2023 Secure Boot certificates',
          (c) => save(c, {
            'efidisk0': '$value,ms-cert=2023k',
          }, confirm: 'Pause BitLocker inside Windows first, or it asks for its recovery key at the next start'),
          false,
        ),
      if (row != null && row.waits)
        (
          Ic.undo2,
          'Drop the waiting change',
          (c) => runCall(
            c,
            system: system,
            verb: 'PUT',
            path: configPath,
            label: 'Drop the change',
            values: {'revert': _together(key).where((k) => rows[k]?.waits ?? false).join(',')},
          ),
          false,
        ),
      if (set && key != 'rootfs' && _removable(key)) (Ic.trash2, _removeWords(key), (c) => _remove(c, key), true),
    ];
  }

  bool _removable(String key) =>
      _numbered.hasMatch(key) || const {'vmstate', 'cicustom', 'vga'}.contains(key) || _base(key) == 'unused';

  String _removeWords(String key) => isDisk(key) ? 'Detach' : (_base(key) == 'unused' ? 'Destroy' : 'Remove');

  /// Settings Proxmox changes back only as a group.
  static List<String> _together(String key) {
    const groups = [
      {'memory', 'balloon', 'shares', 'allow-ksm'},
      {'sockets', 'cores', 'cpu', 'numa', 'vcpus', 'cpulimit', 'cpuunits', 'affinity'},
      {'boot', 'bootdisk'},
    ];
    for (final g in groups) {
      if (g.contains(key)) return g.toList();
    }
    return [key];
  }

  Future<void> edit(BuildContext context, String key) async {
    final spec = specOf(key);
    if (spec == null) return;
    if (key == 'boot') {
      await openPage<void>(context, BootOrderScreen(this));
      return;
    }
    final group = guest.isVm
        ? switch (key) {
            'memory' || 'balloon' || 'shares' || 'allow-ksm' => const ['memory', 'balloon', 'shares', 'allow-ksm'],
            'sockets' || 'cores' || 'cpu' || 'vcpus' || 'cpulimit' || 'cpuunits' || 'affinity' => const [
              'sockets', 'cores', 'cpu', 'vcpus', 'cpulimit', 'cpuunits', 'affinity', 'numa', //
            ],
            _ => null,
          }
        : switch (key) {
            'memory' || 'swap' => const ['memory', 'swap'],
            'cores' || 'cpulimit' || 'cpuunits' => const ['cores', 'cpulimit', 'cpuunits'],
            _ => null,
          };
    if (spec.parts.isNotEmpty && group == null) {
      final now = valueOf(key) ?? '';
      final text = await editFieldPage(
        context,
        spec: spec,
        name: key,
        value: key == 'smbios1' ? _smbios(now, decode: true) : now,
        system: system,
        place: place,
        pickers: _pick,
      );
      if (text == null || !context.mounted) return;
      final next = key == 'smbios1' ? _smbios(text, decode: false) : text;
      if (next == now) return;
      await save(context, next.isEmpty ? {'delete': key} : {key: next}, label: 'Change ${label(key).toLowerCase()}');
      return;
    }
    final names = group ?? [key];
    await openPage<bool>(
      context,
      CallFormScreen(
        system: system,
        verb: 'PUT',
        path: '/nodes/{node}/${guest.kind}/{vmid}/config',
        place: place,
        title: group == null
            ? label(key)
            : (key == 'memory' || key == 'balloon' || key == 'swap' ? 'Memory' : 'Processors'),
        initial: {
          for (final n in names)
            if (valueOf(n) case final v?)
              n: switch (n) {
                'sshkeys' => _keysText(v),
                'env' => v.replaceAll('\u0000', '\n'),
                // It reads back as stars.
                'cipassword' => null,
                'memory' => parseProps(v, const [FieldSpec('current', defaultKey: true)])['current'] ?? v,
                _ => v,
              },
        },
        plan: FormPlan(
          rest: false,
          groups: [FormGroup('', names)],
          tweaks: {
            'sshkeys': (f) => f.copyWith(multiline: true, help: 'One key on each line'),
            'env': (f) => f.copyWith(multiline: true, secret: true, help: 'One NAME=value on each line'),
            'cipassword': (f) => f.copyWith(secret: true),
          },
        ),
        prepare: (v) => {
          ...v,
          // The server wants the keys encoded once more than usual.
          if (v['sshkeys'] is String) 'sshkeys': Uri.encodeComponent((v['sshkeys']! as String).trim()),
          if (v['env'] is String) 'env': (v['env']! as String).trim().split('\n').join('\u0000'),
        },
        done: 'Saved',
      ),
    );
  }

  static Picker? _pick(FieldSpec f) => proxmoxPicker(ProxmoxProduct.pve, f);

  /// Everything but the ID travels as base64, so that it can hold commas.
  static String _smbios(String text, {required bool decode}) {
    final v = parseProps(text, const []);
    if (decode) {
      if (v.remove('base64') != '1') return printProps(v, const []);
      return printProps({
        for (final e in v.entries)
          e.key: e.key == 'uuid' ? e.value : utf8.decode(base64Decode(e.value), allowMalformed: true),
      }, const []);
    }
    v.remove('base64');
    if (v.isEmpty) return '';
    return printProps({
      for (final e in v.entries) e.key: e.key == 'uuid' ? e.value : base64Encode(utf8.encode(e.value)),
      if (v.keys.any((k) => k != 'uuid')) 'base64': '1',
    }, const []);
  }

  Future<void> _remove(BuildContext context, String key) {
    final destroys = _base(key) == 'unused' || key == 'vmstate' || isCloudDrive(key);
    final text = switch (key) {
      _ when _base(key) == 'unused' => 'The disk ${valueOf(key)} is deleted for good, with everything on it',
      'vmstate' => 'The saved memory is lost. ${guest.name} starts fresh next time',
      'tpmstate0' => 'Keys inside the TPM stop working, like those of BitLocker. It becomes an unused disk',
      'efidisk0' => 'The boot entries are gone. It becomes an unused disk',
      _ when isDisk(key) => 'The disk is taken out and kept as an unused disk. Destroy it there if you don’t need it',
      _ when isCloudDrive(key) => 'The generated drive is deleted. The settings stay, and it can be added again',
      _ => '${label(key)} is taken out of ${guest.name}',
    };
    return save(
      context,
      {'delete': key},
      label: '${_removeWords(key)} ${label(key).toLowerCase()}',
      confirm: text,
      destructive: true,
      typed: destroys && !isCloudDrive(key) ? guest.name : null,
    );
  }

  Future<void> _resize(BuildContext context, String key) => openPage<bool>(
    context,
    FieldsFormScreen(
      system: system,
      title: 'Grow ${label(key).toLowerCase()}',
      submit: 'Grow',
      fields: const [FieldSpec('size', kind: FieldKind.number, label: 'Add, in GiB', optional: false, min: 0.001)],
      plan: FormPlan(
        note: guest.isVm
            ? 'A disk can’t be made smaller again. Inside the VM, the partition still has to be grown'
            : 'A disk can’t be made smaller again. The file system grows with it',
      ),
      preset: const {'size': '10'},
      onSubmit: (c, v) => runCall(
        c,
        system: system,
        verb: 'PUT',
        path: '${guest.path}/resize',
        label: 'Grow ${label(key).toLowerCase()}',
        values: {'disk': key, 'size': '+${v['size']}G'},
      ),
    ),
  );

  Future<void> _move(BuildContext context, String key) => openPage<bool>(
    context,
    CallFormScreen(
      system: system,
      verb: 'POST',
      path: guest.isVm ? '/nodes/{node}/qemu/{vmid}/move_disk' : '/nodes/{node}/lxc/{vmid}/move_volume',
      place: place,
      title: 'Move ${label(key).toLowerCase()}',
      submit: 'Move',
      fixed: {guest.isVm ? 'disk' : 'volume': key},
      plan: FormPlan(
        note: guest.isVm
            ? 'It works while the VM runs. The old copy stays as an unused disk, unless you delete it'
            : 'The container has to be stopped. The old copy stays as an unused disk, unless you delete it',
        groups: const [
          FormGroup('Move', ['storage', 'format', 'delete']),
        ],
        hidden: const {'target-vmid', 'target-disk', 'target-volume', 'skiplock', 'target-digest'},
        tweaks: {'delete': (f) => f.copyWith(label: 'Delete the old copy')},
        pickers: {'storage': pickStorage(guest.isVm ? 'images' : 'rootdir')},
      ),
    ),
  );

  Future<void> _reassign(BuildContext context, String key) => openPage<bool>(
    context,
    CallFormScreen(
      system: system,
      verb: 'POST',
      path: guest.isVm ? '/nodes/{node}/qemu/{vmid}/move_disk' : '/nodes/{node}/lxc/{vmid}/move_volume',
      place: place,
      title: 'Give ${label(key).toLowerCase()} away',
      submit: 'Give',
      fixed: {guest.isVm ? 'disk' : 'volume': key},
      plan: FormPlan(
        note: 'Both guests have to be on ${guest.node}, and this one stopped. It can’t have snapshots',
        groups: [
          FormGroup('To', ['target-vmid', guest.isVm ? 'target-disk' : 'target-volume']),
        ],
        rest: false,
      ),
    ),
  );

  Future<void> _attach(BuildContext context, String key) =>
      (guest.isVm ? vmDisk : ctMount).add(context, this, volume: key);

  Future<void> _changeDisc(BuildContext context, String key) async {
    final now = valueOf(key)!;
    final old = parseProps(now, const [FieldSpec('file', defaultKey: true)]);
    final picked = await _pickDisc(context);
    if (picked == null || !context.mounted) return;
    await save(context, {
      key: printProps(
        {
          'file': picked,
          'media': 'cdrom',
          for (final e in old.entries)
            if (const {'cache', 'aio'}.contains(e.key)) e.key: e.value,
        },
        const [FieldSpec('file', defaultKey: true)],
      ),
    }, label: picked == 'none' ? 'Take the disc out' : 'Change the disc');
  }

  Future<String?> _pickDisc(BuildContext context) async {
    final container = ProviderScope.containerOf(context, listen: false);
    List<Choice> isos;
    try {
      final client = await container.read(systemClientProvider(system).future);
      isos = await pickVolume(const ['iso'])(PickScope(client: client, place: place, values: const {}));
    } catch (e) {
      if (context.mounted) showMessage(context, describeError(e).$2);
      return null;
    }
    if (!context.mounted) return null;
    final picked = await pickChoices(
      context,
      title: 'Disc',
      choices: [
        const Choice('none', label: 'No disc'),
        const Choice('cdrom', label: 'The drive of the node'),
        ...isos,
      ],
    );
    return picked?.firstOrNull;
  }
}

/// Something that can be added to a guest.
class NewDevice {
  const NewDevice(
    this.base,
    this.label, {
    this.detail,
    this.buses = const [],
    this.fields = const [],
    this.hidden = const {},
    this.initial = '',
    this.compose,
    this.once,
    this.when,
    this.fixed,
    this.note,
  });

  /// `net` for net0, net1 and so on, or the whole name with [once].
  final String base;
  final String label;
  final String? detail;

  /// The buses to pick from, for disks.
  final List<String> buses;

  /// Asked beside the settings the server knows for it.
  final List<FieldSpec> fields;
  final Set<String> hidden;

  /// The value the form starts with.
  final String initial;

  /// Puts [fields] into the first part of the value.
  final String Function(Map<String, Object?> values)? compose;

  /// There can only be one.
  final bool? once;
  final bool Function(GuestEditor e)? when;

  /// Added as it is, with no questions.
  final String? fixed;
  final String? note;

  String _key(GuestEditor e, [String? bus]) => (once ?? false) ? base : e.free(bus ?? base);

  bool offered(GuestEditor e) {
    if ((once ?? false) && e.rows.containsKey(base)) return false;
    if (e.method?.field(buses.isEmpty ? _key(e) : '${buses.first}0') == null) return false;
    return when?.call(e) ?? true;
  }

  Future<void> add(BuildContext context, GuestEditor e, {String? volume}) async {
    if (fixed != null) {
      await e.save(context, {_key(e): fixed}, label: 'Add ${label.toLowerCase()}', confirm: detail);
      return;
    }
    if (fields.isEmpty && buses.isEmpty && volume == null) {
      final key = _key(e);
      final text = await editFieldPage(
        context,
        spec: e.specOf(key)!,
        name: key,
        value: initial,
        system: e.system,
        place: e.place,
        pickers: GuestEditor._pick,
      );
      if (text == null || text.isEmpty || !context.mounted) return;
      await e.save(context, {key: text}, label: 'Add ${label.toLowerCase()}');
      return;
    }
    // One form for every bus: a setting shows for the buses that have it.
    final from = buses.isEmpty ? [base] : buses;
    final parts = <String, FieldSpec>{};
    final owners = <String, List<String>>{};
    for (final b in from) {
      for (final f in e.specOf((once ?? false) ? base : '${b}0')?.parts ?? const <FieldSpec>[]) {
        if (hidden.contains(f.name) || f.defaultKey || f.alias != null || fields.any((x) => x.name == f.name)) continue;
        parts.putIfAbsent(f.name, () => f);
        owners.putIfAbsent(f.name, () => []).add(b);
      }
    }
    final asked = [if (volume == null) ...fields, if (volume != null) ...fields.where((f) => f.name == 'mp')];
    await openPage<bool>(
      context,
      FieldsFormScreen(
        system: e.system,
        title: volume == null ? label : 'Attach ${e.label(volume).toLowerCase()}',
        typeKey: buses.isEmpty ? null : '@bus',
        place: e.place,
        submit: volume == null ? 'Add' : 'Attach',
        plan: FormPlan(
          note: note,
          groups: [
            FormGroup(label, [if (buses.isNotEmpty) '@bus', for (final f in asked) f.name]),
          ],
          pickers: {'@storage': pickStorage(e.guest.isVm ? 'images' : 'rootdir')},
        ),
        fields: [
          if (buses.isNotEmpty)
            FieldSpec(
              '@bus',
              kind: FieldKind.choice,
              label: 'Bus',
              optional: false,
              options: buses,
              optionLabels: const {'scsi': 'SCSI', 'virtio': 'VirtIO', 'sata': 'SATA', 'ide': 'IDE'},
            ),
          ...asked,
          for (final f in parts.values)
            f.copyWith(
              types: buses.isEmpty || owners[f.name]!.length == buses.length ? const [] : owners[f.name],
              optional: true,
            ),
        ],
        preset: {
          if (buses.isNotEmpty) '@bus': buses.first,
          for (final f in asked)
            if (f.fallback != null) f.name: f.fallback,
          ...parseProps(initial, const []),
        },
        onSubmit: (context, v) {
          final key = _key(e, v['@bus'] as String?);
          final first = volume == null ? compose!(v) : e.valueOf(volume)!;
          final rest = {
            for (final x in v.entries)
              if (!x.key.startsWith('@'))
                x.key: switch (x.value) {
                  final bool b => b ? '1' : '0',
                  final List<dynamic> l => l.join(';'),
                  final o => '$o',
                },
          };
          return e.save(context, {
            key: [first, printProps(rest, const [])].where((s) => s.isNotEmpty).join(','),
          }, label: 'Add ${label.toLowerCase()}');
        },
      ),
    );
  }
}

const _storage = FieldSpec('@storage', label: 'Storage', optional: false);
const _size = FieldSpec(
  '@size',
  kind: FieldKind.number,
  label: 'Size, in GiB',
  optional: false,
  min: 0.001,
  fallback: '32',
);

String _newVolume(Map<String, Object?> v) => '${v['@storage']}:${v['@size'] ?? 1}';

const vmDisk = NewDevice(
  'scsi',
  'Hard disk',
  detail: 'A new, empty disk',
  buses: ['scsi', 'virtio', 'sata', 'ide'],
  fields: [_storage, _size],
  hidden: {'media', 'size', 'import-from', 'file', 'volume'},
  compose: _newVolume,
);

const ctMount = NewDevice(
  'mp',
  'Mount point',
  detail: 'Another disk at a path of its own',
  fields: [
    _storage,
    _size,
    FieldSpec('mp', label: 'Path in the container', optional: false, hint: '/data'),
  ],
  hidden: {'size', 'volume'},
  compose: _newVolume,
  note: 'It isn’t part of backups unless you turn that on',
);

const _notForDiscs = {
  'media', 'size', 'import-from', 'file', 'volume', 'discard', 'iothread', 'ssd', 'ro', 'backup', 'replicate', //
  'format', 'serial', 'wwn', 'model', 'mbps', 'iops', 'detect_zeroes', 'werror', 'rerror', 'snapshot', 'shared',
  'cyls', 'heads', 'secs', 'trans', 'queues', 'scsiblock', 'product', 'vendor', 'cache', 'aio',
};

final vmDevices = <NewDevice>[
  vmDisk,
  NewDevice(
    'scsi',
    'Disk from an image',
    detail: 'From a storage with content of the kind import',
    buses: const ['scsi', 'virtio', 'sata', 'ide'],
    fields: const [
      _storage,
      FieldSpec('import-from', label: 'Image', optional: false),
    ],
    hidden: const {'media', 'size', 'file', 'volume'},
    compose: (v) => '${v['@storage']}:0',
  ),
  NewDevice(
    'ide',
    'CD drive',
    buses: const ['ide', 'sata', 'scsi'],
    fields: const [FieldSpec('@iso', label: 'Disc', format: 'pve-volume-iso', hint: 'Empty for no disc')],
    hidden: _notForDiscs,
    initial: 'media=cdrom',
    compose: (v) => '${v['@iso'] ?? 'none'},media=cdrom',
  ),
  const NewDevice('net', 'Network card', initial: 'model=virtio,bridge=vmbr0,firewall=1'),
  NewDevice(
    'ide',
    'Cloud-init drive',
    detail: 'Hands name, user, keys and addresses to a cloud image',
    buses: const ['ide', 'sata', 'scsi'],
    fields: const [_storage],
    hidden: _notForDiscs.difference(const {'format'}),
    compose: (v) => '${v['@storage']}:cloudinit',
    when: (e) => !e.rows.keys.any(e.isCloudDrive),
  ),
  NewDevice(
    'efidisk0',
    'EFI disk',
    detail: 'Keeps the boot settings of a VM with UEFI',
    once: true,
    fields: const [_storage],
    hidden: const {'size', 'file', 'volume'},
    initial: 'efitype=4m,pre-enrolled-keys=1',
    compose: (v) => '${v['@storage']}:1',
  ),
  NewDevice(
    'tpmstate0',
    'TPM',
    detail: 'Windows 11 wants one',
    once: true,
    fields: const [_storage],
    hidden: const {'size', 'file', 'volume'},
    initial: 'version=v2.0',
    compose: (v) => '${v['@storage']}:1',
    note: 'The version can’t be changed later',
  ),
  const NewDevice('usb', 'USB device', detail: 'Hands a device of the node to the VM'),
  const NewDevice('hostpci', 'PCI device', detail: 'Hands a card of the node to the VM, like a graphics card'),
  const NewDevice(
    'serial',
    'Serial port',
    detail: 'Lets the terminal connect to the VM. It works after a full stop and start',
    fixed: 'socket',
  ),
  const NewDevice('audio0', 'Audio device', once: true, initial: 'device=ich9-intel-hda,driver=spice'),
  const NewDevice(
    'rng0',
    'Random number source',
    once: true,
    initial: 'source=/dev/urandom,max_bytes=1024,period=1000',
  ),
  const NewDevice('virtiofs', 'Shared directory', detail: 'A directory of the node, over Virtiofs'),
  const NewDevice('numa', 'NUMA node', detail: 'Ties CPUs and memory to parts of the node'),
  const NewDevice('parallel', 'Parallel port'),
];

final ctDevices = <NewDevice>[
  ctMount,
  const NewDevice('net', 'Network card', initial: 'bridge=vmbr0,firewall=1,ip=dhcp,type=veth'),
  const NewDevice('dev', 'Device', detail: 'A device of the node, like /dev/ttyUSB0'),
];

/// What a VM starts from, in order.
class BootOrderScreen extends StatefulWidget {
  const BootOrderScreen(this.e, {super.key});
  final GuestEditor e;

  @override
  State<BootOrderScreen> createState() => _BootOrderScreenState();
}

class _BootOrderScreenState extends State<BootOrderScreen> {
  late final List<String> _all;
  late final Set<String> _on;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final e = widget.e;
    final order = (parseProps(e.valueOf('boot') ?? '', const [])['order'] ?? '')
        .split(';')
        .where((k) => k.isNotEmpty)
        .toList();
    final able = [
      for (final k in e.rows.keys)
        if (!e.isCloudDrive(k) &&
            (_bus.hasMatch(k) || const {'net', 'hostpci', 'usb'}.contains(_base(k)) && _numbered.hasMatch(k)))
          k,
    ];
    _on = {...order.where(able.contains)};
    _all = [..._on, ...able.where((k) => !_on.contains(k))];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Boot order')),
    body: ReorderableListView(
      padding: const EdgeInsets.only(top: Space.x2, bottom: Space.x12),
      onReorderItem: (from, to) => setState(() => _all.insert(to, _all.removeAt(from))),
      children: [
        for (final (i, k) in _all.indexed)
          CheckboxListTile(
            key: ValueKey(k),
            value: _on.contains(k),
            onChanged: (v) => setState(() => v! ? _on.add(k) : _on.remove(k)),
            title: Text(widget.e.label(k)),
            subtitle: Text(
              widget.e.valueOf(k) ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: monoStyle(context, size: 11.5),
            ),
            secondary: ReorderableDragStartListener(index: i, child: const Icon(Ic.gripVertical, size: 18)),
            controlAffinity: ListTileControlAffinity.leading,
          ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Space.x4),
        child: FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final ok = await widget.e.save(
                    context,
                    {'boot': 'order=${_all.where(_on.contains).join(';')}'},
                    label: 'Change the boot order',
                    confirm: _on.isEmpty ? 'With nothing ticked the VM finds nothing to start' : null,
                  );
                  if (!context.mounted) return;
                  setState(() => _busy = false);
                  if (ok) Navigator.of(context).pop();
                },
          child: const Text('Save'),
        ),
      ),
    ),
  );
}
