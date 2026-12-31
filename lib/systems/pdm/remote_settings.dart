import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../pve/models.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'models.dart';
import 'remotes.dart';

/// The entry of a server in Datacenter Manager's own settings.
final remotesArea = Area(
  'Servers',
  Ic.server,
  '/remotes/remote',
  item: '/remotes/remote/{id}',
  reads: false,
  subtitle: 'Addresses and sign-in of each one',
  line: (j) => dots([
    j.str('type') == 'pbs' ? 'Backup Server' : 'Proxmox VE',
    [for (final n in j.strs('nodes')) n.split(',').first].join(', '),
    j.str('folder'),
  ]),
  state: (j) => flag(j, 'disable') ? ('Off', Tone.idle) : ('On', Tone.success),
  edit: FormPlan(
    groups: const [
      FormGroup('Server', ['nodes', 'web-url', 'folder', 'disable']),
      FormGroup('Sign-in', ['authid', 'token']),
    ],
    hidden: const {'acl-digest', 'digest'},
    tweaks: {
      'nodes': (f) => f.copyWith(label: 'Addresses', help: 'Each with its fingerprint: host:8006,fingerprint=AA:BB…'),
      'web-url': (f) => f.copyWith(label: 'Its web page', help: 'Empty for the first address'),
      'authid': (f) => f.copyWith(label: 'API token', help: 'Like root@pam!manager'),
      'token': (f) => f.copyWith(label: 'Secret', help: 'Empty to keep the present one', secret: true),
      'disable': (f) => f.copyWith(label: 'Leave it out for now'),
    },
    pickers: {'folder': pickFolder},
  ),
  hidden: const {'token'},
  shown: {'disable': (v, _) => v == true ? 'Yes' : 'No'},
  deletePlan: FormPlan(tweaks: {'delete-token': (f) => f.copyWith(label: 'Also delete its API token on that server')}),
  deleteText: (j) =>
      '${j.str('id')} leaves the list, with its permissions here and the figures collected so far. The server itself and '
      'its guests stay as they are',
  typedDelete: true,
);

Future<List<Choice>> pickFolder(PickScope s) async => [
  for (final f in jList(await s.client.get('/config/folders'))) Choice(f.str('folder'), detail: f.str('comment')),
];

/// The certificate each address of a server shows, against the one that
/// Datacenter Manager remembers.
class CertificateScreen extends ConsumerStatefulWidget {
  const CertificateScreen({super.key, required this.system, required this.r});

  final String system;
  final Remote r;

  @override
  ConsumerState<CertificateScreen> createState() => _CertificateScreenState();
}

class _CertificateScreenState extends ConsumerState<CertificateScreen> {
  /// What each address showed: a fingerprint, `trusted`, or an error.
  final _found = <String, (String, String)>{};
  bool _busy = false;

  static String _print(String node) => RegExp('fingerprint=([0-9A-Fa-f:]+)').firstMatch(node)?[1] ?? '';

  @override
  void initState() {
    super.initState();
    unawaited(_probe());
  }

  Future<void> _probe() async {
    final client = await ref.read(systemClientProvider(widget.system).future);
    for (final node in widget.r.j.strs('nodes')) {
      final host = node.split(',').first;
      (String, String) got;
      try {
        final a = await client.post(
          '/remotes/remote/${Uri.encodeComponent(widget.r.name)}/probe-certificate',
          body: {'node': host},
        );
        final other = a is Map ? J.of(a).obj('UntrustedCertificate') : const J({});
        got = other.raw.isEmpty ? ('trusted', '') : (other.str('fingerprint'), other.str('subject'));
      } on SystemException catch (e) {
        got = ('', e.message);
      }
      if (!mounted) return;
      setState(() => _found[host] = got);
    }
  }

  Future<void> _accept() async {
    setState(() => _busy = true);
    final now = J.of(
      await (await ref.read(
        systemClientProvider(widget.system).future,
      )).get('/remotes/remote/${Uri.encodeComponent(widget.r.name)}/config'),
    );
    if (!mounted) return;
    final nodes = [
      for (final n in now.strs('nodes'))
        switch (_found[n.split(',').first]) {
          ('trusted', _) => n.split(',').first,
          (final f, _) when f.isNotEmpty => '${n.split(',').first},fingerprint=$f',
          _ => n,
        },
    ];
    final ok = await runCall(
      context,
      system: widget.system,
      verb: 'PUT',
      path: '/remotes/remote/${Uri.encodeComponent(widget.r.name)}',
      values: {'nodes': nodes},
      label: 'Trust the new certificate',
      confirm:
          'Compare the fingerprints with the ones the server itself shows first. Somebody in between could read the token',
      done: 'Saved',
    );
    if (mounted) {
      setState(() => _busy = false);
      if (ok) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodes = widget.r.j.strs('nodes');
    bool same(String n) =>
        (_found[n.split(',').first]?.$1 ?? '').toLowerCase() == _print(n).toLowerCase() && _print(n).isNotEmpty;
    final changed = [
      for (final n in nodes)
        if (_found[n.split(',').first]?.$1 case final f? when f.isNotEmpty && f != 'trusted' && !same(n)) n,
    ];
    return Scaffold(
      appBar: AppBar(title: Text('Certificate of ${widget.r.name}')),
      body: ListView(
        padding: pagePadding,
        children: [
          for (final n in nodes) ...[
            PageHeader(n.split(',').first),
            FactsPanel(
              [
                ('Remembered', _print(n).isEmpty ? 'Nothing: it has to be trusted by itself' : _print(n)),
                (
                  'Shown now',
                  switch (_found[n.split(',').first]) {
                    null => 'Asking…',
                    ('trusted', _) => 'A certificate that every system trusts',
                    ('', final e) => e,
                    (final f, _) => f,
                  },
                ),
              ],
              mono: const {'Remembered', 'Shown now'},
            ),
            Padding(
              padding: const EdgeInsets.only(top: Space.x2),
              child: switch (_found[n.split(',').first]) {
                null => const LinearProgressIndicator(minHeight: 2),
                ('', _) => const StatusLabel('', text: 'Can’t be reached', tone: Tone.danger),
                _ when same(n) => const StatusLabel('', text: 'The same', tone: Tone.success),
                ('trusted', _) => const StatusLabel('', text: 'Trusted', tone: Tone.success),
                _ => const StatusLabel('', text: 'Another one than before', tone: Tone.danger),
              },
            ),
          ],
          if (changed.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.x5),
              child: FilledButton(
                onPressed: _busy ? null : _accept,
                child: Text(changed.length == 1 ? 'Trust the new one' : 'Trust the new ones'),
              ),
            ),
        ],
      ),
    );
  }
}

/// What is installed on each node, side by side.
class PackageVersionsScreen extends ConsumerWidget {
  const PackageVersionsScreen({super.key, required this.system, required this.remote});

  final String system;
  final String remote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/remotes/remote/${Uri.encodeComponent(remote)}/package-versions';
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(title: const Text('Package versions')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final nodes = jList(data);
          if (nodes.isEmpty) {
            return const EmptyState(
              icon: Ic.package,
              title: 'Not collected yet',
              message: 'The manager reads them together with the updates, now and then',
            );
          }
          return ListView(
            padding: pagePadding,
            children: [
              for (final n in nodes) ...[
                PageHeader(n.str('node')),
                FactsPanel([
                  ('Running', dots([n.str('running-version'), n.str('running-kernel')])),
                  ('Read', when(n, 'last-refresh')),
                  for (final v in n.objs('versions')) (v.str('package'), v.str('version', 'Not installed')),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

enum _Bulk {
  start('Start', 'start'),
  shutdown('Shut down', 'shutdown'),
  hibernate('Hibernate', 'hibernate'),
  migrate('Move', 'migrate');

  const _Bulk(this.label, this.path);
  final String label;
  final String path;
}

/// One step on many guests, on one server or on all of them.
class RemoteBulkScreen extends ConsumerStatefulWidget {
  const RemoteBulkScreen({super.key, required this.system, this.remote});

  final String system;
  final String? remote;

  @override
  ConsumerState<RemoteBulkScreen> createState() => _RemoteBulkScreenState();
}

class _RemoteBulkScreenState extends ConsumerState<RemoteBulkScreen> {
  _Bulk _kind = _Bulk.start;
  String _filter = '';
  final _on = <String>{};
  bool _force = false;
  final _timeout = TextEditingController(text: '180');
  final _workers = TextEditingController();
  String? _target;
  bool _busy = false;

  bool _fits(Guest g) => switch (_kind) {
    _Bulk.start => !g.running && !g.template,
    _Bulk.shutdown => g.running,
    _Bulk.hibernate => g.running && g.isVm,
    _Bulk.migrate => g.node != _target,
  };

  @override
  void dispose() {
    _timeout.dispose();
    _workers.dispose();
    super.dispose();
  }

  static String _key(Guest g) => '${g.remote}/${g.vmid}';

  Future<void> _run(List<Guest> guests) async {
    setState(() => _busy = true);
    final byRemote = <String, List<int>>{};
    for (final g in guests) {
      byRemote.putIfAbsent(g.remote!, () => []).add(g.vmid);
    }
    final text = switch (_kind) {
      _Bulk.start => 'They are started in their start order',
      _Bulk.shutdown =>
        _force
            ? 'One that isn’t off after ${_timeout.text} seconds is cut off, and loses what it hadn’t saved'
            : 'They are asked to shut down',
      _Bulk.hibernate => 'Their memory is written to storage and they turn off',
      _Bulk.migrate => 'They move to $_target. Running containers are stopped here and started there',
    };
    var ok = true;
    for (final (i, e) in byRemote.entries.indexed) {
      if (!mounted) return;
      ok = await runCall(
        context,
        system: widget.system,
        verb: 'POST',
        path: '/pve/remotes/${Uri.encodeComponent(e.key)}/bulk-action/guest/${_kind.path}',
        values: {
          'vms': e.value,
          if (_kind == _Bulk.shutdown) ...{'force-stop': _force, 'timeout': int.tryParse(_timeout.text) ?? 180},
          if (int.tryParse(_workers.text) case final n? when n > 0) 'max-workers': n,
          if (_kind == _Bulk.migrate) ...{'target': _target, 'online': true, 'with-local-disks': true},
        },
        label: '${_kind.label} ${e.value.length} on ${e.key}',
        confirm: i == 0 ? '${guests.length} guests on ${byRemote.keys.join(', ')}. $text' : null,
        confirmLabel: _kind.label,
        destructive: _kind == _Bulk.shutdown && _force,
      );
      if (!ok) break;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final value = watchRemotes(ref, widget.system);
    final remotes = [
      for (final r in value.value ?? const <Remote>[])
        if (!r.isBackup && (widget.remote == null || r.name == widget.remote)) r,
    ];
    final words = _filter.split(' ').where((w) => w.isNotEmpty);
    final shown = [
      for (final r in remotes)
        for (final g in r.guests)
          if (_fits(g) && matchesWords('${g.vmid} ${g.name} ${g.node} ${g.pool} ${r.name} ${g.tags.join(' ')}', words))
            g,
    ];
    final picked = [
      for (final g in shown)
        if (_on.contains(_key(g))) g,
    ];
    final nodes = remotes.length == 1
        ? remotes.first.resources.nodes.where((n) => n.online).toList()
        : const <NodeRow>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Bulk actions')),
      body: SystemBody(
        system: widget.system,
        value: value,
        onRetry: () => refreshRemotes(ref, widget.system),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
              child: Row(
                children: [
                  for (final k in _Bulk.values)
                    if (k != _Bulk.migrate || nodes.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(right: Space.x2),
                        child: ChoiceChip(
                          label: Text(k.label),
                          selected: _kind == k,
                          onSelected: (_) => setState(() {
                            _kind = k;
                            _on.clear();
                          }),
                        ),
                      ),
                ],
              ),
            ),
            if (_kind == _Bulk.shutdown)
              SwitchListTile(
                title: const Text('Cut off what doesn’t shut down in time'),
                value: _force,
                onChanged: (v) => setState(() => _force = v),
              ),
            if (_kind == _Bulk.migrate)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
                child: DropdownButtonFormField<String>(
                  initialValue: _target,
                  items: [for (final n in nodes) DropdownMenuItem(value: n.name, child: Text(n.name))],
                  onChanged: (v) => setState(() => _target = v),
                  decoration: const InputDecoration(labelText: 'To node'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
              child: Row(
                children: [
                  if (_kind == _Bulk.shutdown) ...[
                    Expanded(
                      child: FormText(
                        controller: _timeout,
                        label: 'Wait this many seconds',
                        keyboard: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: Space.x3),
                  ],
                  Expanded(
                    child: FormText(controller: _workers, label: 'At a time', keyboard: TextInputType.number),
                  ),
                ],
              ),
            ),
            ListFilterField(
              hint: 'Name, tag, pool, node or server, -word to leave out',
              onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
            ),
            CheckboxListTile(
              tristate: true,
              value: picked.isEmpty
                  ? false
                  : picked.length == shown.length
                  ? true
                  : null,
              title: const Text('All of these'),
              onChanged: (_) => setState(() {
                final all = picked.length == shown.length;
                for (final g in shown) {
                  all ? _on.remove(_key(g)) : _on.add(_key(g));
                }
              }),
            ),
            const Divider(),
            Expanded(
              child: shown.isEmpty
                  ? const NoMatches()
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final g = shown[i];
                        return CheckboxListTile(
                          value: _on.contains(_key(g)),
                          onChanged: (v) => setState(() => (v ?? false) ? _on.add(_key(g)) : _on.remove(_key(g))),
                          title: Text('${g.vmid} ${g.name}'),
                          subtitle: Text(
                            dots([g.remote, g.node, g.words]),
                            style: context.text.bodySmall!.copyWith(color: context.palette.textMuted),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: EditorBar(
        dirty: false,
        busy: _busy,
        status: '${picked.length} of ${shown.length} guests picked',
        primaryLabel: _kind.label,
        onPrimary: picked.isEmpty || (_kind == _Bulk.migrate && _target == null) ? null : () => _run(picked),
      ),
    );
  }
}

/// Adds a Proxmox server to Datacenter Manager: looks at its certificate,
/// signs in there, and saves what it found.
class AddRemoteScreen extends StatelessWidget {
  const AddRemoteScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Add a server',
    submit: 'Look at it',
    typeKey: 'way',
    fields: const [
      FieldSpec(
        'type',
        kind: FieldKind.choice,
        label: 'Product',
        optional: false,
        options: ['pve', 'pbs'],
        optionLabels: {'pve': 'Proxmox VE', 'pbs': 'Backup Server'},
      ),
      FieldSpec('hostname', label: 'Address', optional: false, hint: 'pve.example.com:8006'),
      FieldSpec('id', label: 'Name in the list', help: 'Empty for the name it gives itself'),
      FieldSpec(
        'way',
        kind: FieldKind.choice,
        label: 'Sign in with',
        optional: false,
        options: ['password', 'token'],
        optionLabels: {'password': 'Password, to make an API token', 'token': 'An API token it has already'},
      ),
      FieldSpec('user', label: 'User', optional: false, hint: 'root@pam', types: ['password']),
      FieldSpec('password', label: 'Password', optional: false, secret: true, types: ['password']),
      FieldSpec(
        'create-token',
        label: 'Name of the new token',
        optional: false,
        help: 'It may do everything there. The password itself isn’t kept',
        types: ['password'],
      ),
      FieldSpec('authid', label: 'API token', optional: false, hint: 'root@pam!manager', types: ['token']),
      FieldSpec('secret', label: 'Secret', optional: false, secret: true, types: ['token']),
      FieldSpec('folder', label: 'Folder'),
    ],
    plan: FormPlan(
      note: 'An account with two-factor can’t sign in with its password here. Make an API token on that server instead',
      groups: const [
        FormGroup('Server', ['type', 'hostname', 'id', 'folder']),
        FormGroup('Sign-in', ['way', 'user', 'password', 'create-token', 'authid', 'secret']),
      ],
      pickers: {'folder': pickFolder},
    ),
    preset: const {'type': 'pve', 'way': 'password', 'user': 'root@pam', 'create-token': 'datacenter-manager'},
    onSubmit: _add,
  );

  Future<bool> _add(BuildContext context, Map<String, Object?> v) async {
    final type = '${v['type']}';
    final host = '${v['hostname']}'.trim().replaceFirst(RegExp('^https?://'), '').replaceFirst(RegExp(r'/.*$'), '');
    final client = await ProviderScope.containerOf(context, listen: false).read(systemClientProvider(system).future);
    const long = Duration(seconds: 60);
    try {
      String? fingerprint;
      final cert = await client.send('POST', '/$type/probe-tls', body: {'hostname': host}, timeout: long);
      final other = cert is Map ? J.of(cert).obj('UntrustedCertificate') : const J({});
      if (other.raw.isNotEmpty) {
        fingerprint = other.str('fingerprint');
        if (!context.mounted) return false;
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Is this your server?'),
            content: SingleChildScrollView(
              child: Text(
                '$host shows a certificate that no authority vouches for. Compare its fingerprint with the one the server '
                'itself shows:\n\n$fingerprint\n\n${other.str('subject')}',
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('It is')),
            ],
          ),
        );
        if (yes != true) return false;
      }
      final byPassword = v['way'] == 'password';
      final authid = '${byPassword ? v['user'] : v['authid']}'.trim(),
          secret = byPassword ? v['password'] : v['secret'];
      final found = J.of(
        await client.send(
          'POST',
          '/$type/scan',
          body: {'hostname': host, 'fingerprint': ?fingerprint, 'authid': authid, 'token': secret},
          timeout: long,
        ),
      );
      if (!context.mounted) return false;
      final id = '${v['id'] ?? ''}'.trim();
      final nodes = found.strs('nodes');
      return await runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/remotes/remote',
        label: 'Add ${id.isEmpty ? found.str('id', host) : id}',
        confirm:
            'Found ${nodes.length == 1 ? 'one server' : '${nodes.length} nodes'}: '
            '${[for (final n in nodes) n.split(',').first].join(', ')}.'
            '${byPassword ? ' A token named ${v['create-token']} that may do everything is made there.' : ''}',
        values: {
          'type': type,
          'id': id.isEmpty ? found.str('id', host.split(':').first) : id,
          'nodes': nodes.isEmpty ? ['$host${fingerprint == null ? '' : ',fingerprint=$fingerprint'}'] : nodes,
          'authid': authid,
          'token': secret,
          if (byPassword) 'create-token': v['create-token'],
          'folder': v['folder'],
        },
        done: 'Added',
      );
    } on SystemException catch (e) {
      if (context.mounted) showMessage(context, e.message);
      return false;
    }
  }
}
