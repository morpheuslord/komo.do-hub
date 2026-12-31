import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import 'access.dart';
import 'container_screen.dart' show since;
import 'models.dart';
import 'portainer_client.dart';
import 'volumes.dart' show atNode, nodeOf;

/// Networks Docker makes itself. They can't be removed.
const _builtIn = {'bridge', 'host', 'none', 'ingress', 'nat', 'docker_gwbridge', 'podman'};

/// The networks of an environment.
class NetworksView extends ConsumerStatefulWidget {
  const NetworksView({super.key, required this.system, required this.env, required this.swarm});

  final String system;
  final Env env;
  final bool swarm;

  @override
  ConsumerState<NetworksView> createState() => _NetworksViewState();
}

class _NetworksViewState extends ConsumerState<NetworksView> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env, path = env.docker('/networks');
    final value = watchGet(ref, system, path);
    final access = watchAccess(ref, system);
    return Scaffold(
      floatingActionButton: access.can('POST', '/endpoints/{env}/docker/networks/create')
          ? CreateButton(
              label: 'New network',
              onPressed: () =>
                  openPage<void>(context, NetworkFormScreen(system: system, env: env, swarm: widget.swarm)),
            )
          : null,
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = jList(data)
            ..sort((a, b) {
              final own = (_builtIn.contains(a.str('Name')) ? 1 : 0) - (_builtIn.contains(b.str('Name')) ? 1 : 0);
              return own != 0 ? own : a.str('Name').compareTo(b.str('Name'));
            });
          final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final shown = [
            for (final n in all)
              if (words.every('${n.str('Name')} ${n.str('Driver')} ${_subnets(n)}'.toLowerCase().contains)) n,
          ];
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path),
            child: ListView(
              padding: pagePadding,
              children: [
                ListFilterField(hint: 'Name or subnet', onChanged: (v) => setState(() => _filter = v)),
                if (shown.isEmpty) const NoMatches(),
                if (shown.isNotEmpty)
                  LinkPanel([
                    for (final n in shown)
                      LinkRow(
                        Ic.network,
                        n.str('Name'),
                        () => openPage<void>(context, NetworkScreen(system: system, env: env, row: n)),
                        subtitle: dots([
                          n.str('Driver'),
                          _subnets(n),
                          if (n.boolean('Internal')) 'no way out',
                          nodeOf(n),
                        ]),
                      ),
                  ]),
                if (access.can('POST', '/endpoints/{env}/docker/networks/prune'))
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: Space.x3),
                      child: TextButton.icon(
                        onPressed: () => runCall(
                          context,
                          system: system,
                          verb: 'POST',
                          path: env.docker('/networks/prune'),
                          label: 'Remove unused networks',
                          confirm:
                              'Every network without a container is removed, also those of stopped stacks. A stack '
                              'makes its own again when it starts',
                          confirmLabel: 'Remove',
                          destructive: true,
                          done: 'Unused networks removed',
                        ),
                        icon: const Icon(Ic.trash2, size: 16),
                        label: const Text('Remove unused networks'),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _subnets(J n) => n.obj('IPAM').objs('Config').map((c) => c.str('Subnet')).where((s) => s.isNotEmpty).join(', ');

const _fixed = ['macvlan', 'ipvlan'];
const _any = ['bridge', 'overlay', 'macvlan', 'ipvlan', 'other'];

/// A new network.
class NetworkFormScreen extends StatelessWidget {
  const NetworkFormScreen({super.key, required this.system, required this.env, required this.swarm});

  final String system;
  final Env env;
  final bool swarm;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'New network',
    submit: 'Create',
    typeKey: 'Driver',
    place: env.place,
    preset: {'Driver': swarm ? 'overlay' : 'bridge'},
    fields: [
      const FieldSpec('Name', label: 'Name', optional: false),
      FieldSpec(
        'Driver',
        label: 'Kind',
        kind: FieldKind.choice,
        optional: false,
        options: ['bridge', if (swarm) 'overlay', 'macvlan', 'ipvlan', 'other', if (swarm) 'config', if (swarm) 'from'],
        optionLabels: const {
          'bridge': 'Bridge: containers of one machine',
          'overlay': 'Overlay: across the machines of a swarm',
          'macvlan': 'Macvlan: own addresses in your network',
          'ipvlan': 'IPvlan: own addresses, one hardware address',
          'other': 'Another driver',
          'config': 'Macvlan for a swarm, step 1: the addresses of one machine',
          'from': 'Macvlan for a swarm, step 2: one network from them',
        },
      ),
      const FieldSpec('driver', label: 'Driver', format: 'docker-network-driver', types: ['other'], optional: false),
      const FieldSpec(
        'parent',
        label: 'Network card of the machine',
        hint: 'eth0',
        types: [..._fixed, 'config'],
        optional: false,
      ),
      if (swarm)
        const FieldSpec(
          'from',
          label: 'Addresses',
          types: ['from'],
          optional: false,
          help: 'The name that step 1 was given. It has to be there on every machine',
        ),
      const FieldSpec(
        'subnet',
        label: 'Subnet',
        hint: '172.30.0.0/16',
        help: 'Docker picks a free one when empty',
        types: [..._any, 'config'],
      ),
      const FieldSpec('gateway', label: 'Gateway', hint: '172.30.0.1', types: [..._any, 'config']),
      const FieldSpec('range', label: 'Only give out', hint: '172.30.5.0/24', types: [..._any, 'config']),
      const FieldSpec(
        'taken',
        label: 'Never give out',
        kind: FieldKind.list,
        hint: '172.30.0.2',
        types: [..._any, 'config'],
      ),
      const FieldSpec('subnet6', label: 'IPv6 subnet', hint: 'fd00:30::/64', types: [..._any, 'config']),
      const FieldSpec('gateway6', label: 'IPv6 gateway', types: [..._any, 'config']),
      const FieldSpec('range6', label: 'Only give out (IPv6)', hint: 'fd00:30::100/120', types: [..._any, 'config']),
      const FieldSpec(
        'taken6',
        label: 'Never give out (IPv6)',
        kind: FieldKind.list,
        hint: 'fd00:30::2',
        types: [..._any, 'config'],
      ),
      const FieldSpec(
        'Internal',
        label: 'No way out',
        kind: FieldKind.boolean,
        help: 'Its containers only reach each other',
        types: [..._any, 'from'],
      ),
      if (swarm)
        const FieldSpec(
          'Attachable',
          label: 'Single containers may join',
          kind: FieldKind.boolean,
          types: ['overlay', 'macvlan', 'from'],
        ),
      const FieldSpec('options', label: 'Driver options', multiline: true, hint: 'key=value'),
      const FieldSpec('labels', label: 'Labels', multiline: true, hint: 'key=value'),
      if (env.isAgent && swarm)
        const FieldSpec('node', label: 'Machine', format: 'docker-node', types: ['bridge', ..._fixed, 'config']),
      ...accessFields(context, system),
    ],
    plan: const FormPlan(
      groups: [
        FormGroup('Network', [
          'Name',
          'Driver',
          'driver',
          'parent',
          'from',
          'subnet',
          'gateway',
          'Internal',
          'Attachable',
        ]),
        accessGroup,
      ],
    ),
    onSubmit: (context, v) {
      final Map<String, Object?> body;
      try {
        body = networkBody(v);
      } on FormatException catch (e) {
        showMessage(context, e.message);
        return Future.value(false);
      }
      final node = '${v['node'] ?? ''}'.trim();
      return runCall(
        context,
        system: system,
        verb: 'POST',
        path: env.docker('/networks/create'),
        values: {
          ...body,
          if (node.isNotEmpty) PortainerClient.nodeKey: node,
          // Only a manager can make what the whole swarm shares.
          if (env.isAgent && swarm && (body['Driver'] == 'overlay' || body['Scope'] == 'swarm'))
            PortainerClient.managerKey: '1',
          accessKey: accessOf(v),
        },
        label: 'Create ${body['Name']}',
        done: '${body['Name']} created',
      );
    },
  );
}

/// The API's shape of a new network.
Map<String, Object?> networkBody(Map<String, Object?> v) {
  String t(String k) => '${v[k] ?? ''}'.trim();
  final kind = t('Driver');
  List<String> taken(String k) => v[k] is List ? [for (final a in v[k]! as List) '$a'.trim()] : const [];
  Map<String, Object?>? pool(String six, String what) {
    final subnet = t('subnet$six');
    if (subnet.isEmpty) {
      if (t('gateway$six').isNotEmpty || t('range$six').isNotEmpty || taken('taken$six').isNotEmpty) {
        throw FormatException('The $what needs its subnet too');
      }
      return null;
    }
    return {
      'Subnet': subnet,
      if (t('gateway$six').isNotEmpty) 'Gateway': t('gateway$six'),
      if (t('range$six').isNotEmpty) 'IPRange': t('range$six'),
      if (taken('taken$six').isNotEmpty)
        'AuxiliaryAddresses': {for (final (i, a) in taken('taken$six').indexed) 'taken$six$i': a},
    };
  }

  final made = kind == 'from';
  final pools = made
      ? const <Map<String, Object?>>[]
      : [?pool('', 'gateway or range'), ?pool('6', 'IPv6 gateway or range')];
  return {
    'Name': t('Name'),
    'Driver': switch (kind) {
      'other' => t('driver'),
      'config' || 'from' => 'macvlan',
      _ => kind,
    },
    'Internal': v['Internal'] == true,
    'Attachable': v['Attachable'] == true,
    'EnableIPv6': !made && t('subnet6').isNotEmpty,
    if (made) ...{
      'Scope': 'swarm',
      'ConfigFrom': {'Network': t('from')},
    } else
      'IPAM': {'Driver': 'default', 'Config': pools},
    if (kind == 'config') 'ConfigOnly': true,
    'Options': {...readPairs('${v['options'] ?? ''}'), if (t('parent').isNotEmpty) 'parent': t('parent')},
    'Labels': readPairs('${v['labels'] ?? ''}'),
  };
}

/// One network and who is in it.
class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key, required this.system, required this.env, required this.row});

  final String system;
  final Env env;
  final J row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = row.str('Name'), path = env.docker('/networks/${row.str('Id')}');
    final value = watchGet(ref, system, path, atNode(row));
    final j = value.hasValue ? J.of(value.value) : row;
    final access = watchAccess(ref, system);
    final can = access.can('POST', '/endpoints/{env}/docker/networks/{id}/connect');
    final boxes = j.obj('Containers').raw;
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          if (can && !_builtIn.contains(name))
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await runCall(
                  context,
                  system: system,
                  verb: 'DELETE',
                  path: path,
                  values: atNode(row),
                  label: 'Remove $name',
                  confirm: boxes.isEmpty
                      ? 'The network is removed'
                      : 'Docker refuses while containers are in it. Take them out first',
                  confirmLabel: 'Remove',
                  destructive: true,
                  done: '$name removed',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, atNode(row)),
        builder: (context, _) => RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path, atNode(row)),
          child: ListView(
            padding: pagePadding,
            children: [
              FactsPanel(
                [
                  ('Kind', j.str('Driver')),
                  ('Reach', j.str('Scope')),
                  for (final c in j.obj('IPAM').objs('Config')) ...[
                    ('Subnet', c.str('Subnet')),
                    ('Gateway', c.str('Gateway')),
                    ('Gives out', c.str('IPRange')),
                  ],
                  ('Way out', j.boolean('Internal') ? 'None' : ''),
                  ('Joining', j.boolean('Attachable') ? 'Single containers may join' : ''),
                  ('Created', since(j.str('Created'))),
                  ('Machine', nodeOf(row)),
                  ('ID', j.str('Id')),
                ],
                mono: const {'ID', 'Subnet', 'Gateway'},
              ),
              PageHeader('Containers in it (${boxes.length})'),
              if (boxes.isEmpty)
                Panel(child: Text('None', style: context.text.bodySmall))
              else
                LinkPanel([
                  for (final e in boxes.entries)
                    LinkRow(
                      Ic.container,
                      J.of(e.value).str('Name'),
                      can && !e.key.startsWith('lb-')
                          ? () => runCall(
                              context,
                              system: system,
                              verb: 'POST',
                              path: '$path/disconnect',
                              values: {'Container': e.key, 'Force': false, ...atNode(row)},
                              label: 'Take ${J.of(e.value).str('Name')} out',
                              confirm: 'It can’t reach the others in $name any more, and they can’t reach it',
                              confirmLabel: 'Take out',
                              destructive: true,
                              done: 'It left $name',
                            )
                          : null,
                      subtitle: dots([
                        J.of(e.value).str('IPv4Address'),
                        J.of(e.value).str('IPv6Address'),
                        J.of(e.value).str('MacAddress'),
                      ]),
                    ),
                ]),
              if (j.strMap('Options').isNotEmpty) ...[
                const PageHeader('Options'),
                PairsPanel(j.strMap('Options'), hide: false),
              ],
              if (j.strMap('Labels').isNotEmpty) ...[
                const PageHeader('Labels'),
                PairsPanel(j.strMap('Labels'), hide: false),
              ],
              const SizedBox(height: Space.x4),
              LinkPanel([
                if (!_builtIn.contains(name))
                  ownershipRow(
                    context,
                    system: system,
                    control: j.obj('Portainer').obj('ResourceControl'),
                    resource: j.str('Id'),
                    type: 4,
                    name: name,
                  ),
                LinkRow(
                  Ic.braces,
                  'Inspect',
                  () =>
                      openPage<void>(context, JsonScreen(system: system, title: name, path: path, query: atNode(row))),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
