import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/forms.dart';
import '../areas/area_screens.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import 'container_form.dart' show portSpec;
import 'environment_areas.dart';
import 'models.dart';

const _groups = {'api-version': '2018-04-01'};

/// Container instances of an Azure account.
class AzureScreen extends ConsumerWidget {
  const AzureScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  String get _base => '/endpoints/${env.id}/azure';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const query = {'api-version': '2016-06-01'};
    final value = watchGet(ref, system, '$_base/subscriptions', query);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(env.name),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Containers'),
              Tab(text: 'More'),
            ],
          ),
        ),
        floatingActionButton: value.hasValue
            ? CreateButton(
                label: 'New container',
                onPressed: () => openPage<void>(context, _NewInstance(system: system, env: env, base: _base)),
              )
            : null,
        body: TabBarView(
          children: [
            SystemBody(
              system: system,
              value: value,
              onRetry: () => refreshGet(ref, system, '$_base/subscriptions', query),
              builder: (context, data) {
                final all = <J>[];
                for (final s in J.of(data).objs('value')) {
                  final path =
                      '$_base/subscriptions/${s.str('subscriptionId')}/providers/Microsoft.ContainerInstance/containerGroups';
                  all.addAll(J.of(watchGet(ref, system, path, _groups).value).objs('value'));
                }
                return ListView(
                  padding: pagePadding,
                  children: [
                    FactsPanel([
                      ('Subscriptions', '${J.of(data).objs('value').length}'),
                      (
                        'Resource groups',
                        '${J.of(data).objs('value').fold(0, (n, s) => n + J.of(watchGet(ref, system, '$_base/subscriptions/${s.str('subscriptionId')}/resourcegroups', const {'api-version': '2018-02-01'}).value).objs('value').length)}',
                      ),
                      ('Containers', '${all.length}'),
                    ]),
                    const SizedBox(height: Space.x4),
                    if (all.isEmpty) const NothingHere('No containers'),
                    if (all.isNotEmpty)
                      LinkPanel([
                        for (final g in all)
                          LinkRow(
                            Ic.container,
                            g.str('name'),
                            () => openPage<void>(context, _Instance(system: system, base: _base, group: g)),
                            subtitle: dots([g.str('location'), _image(g)]),
                          ),
                      ]),
                  ],
                );
              },
            ),
            ListView(
              padding: pagePadding,
              children: [
                EntryGroups(system: system, groups: [('Environment', environmentEntries(env))], place: env.place),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _image(J group) =>
    group.obj('properties').objs('containers').map((c) => c.obj('properties').str('image')).join(', ');

class _Instance extends StatelessWidget {
  const _Instance({required this.system, required this.base, required this.group});

  final String system;
  final String base;
  final J group;

  @override
  Widget build(BuildContext context) {
    final p = group.obj('properties'), ip = p.obj('ipAddress'), name = group.str('name');
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: '$base${group.str('id')}',
                values: _groups,
                label: 'Remove $name',
                confirm: 'The container and everything written inside it are deleted in Azure',
                confirmLabel: 'Remove',
                destructive: true,
                typeToConfirm: name,
                done: '$name removed',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: ListView(
        padding: pagePadding,
        children: [
          FactsPanel(
            [
              ('State', p.obj('instanceView').str('state', p.str('provisioningState'))),
              ('Place', group.str('location')),
              ('System', p.str('osType')),
              ('Address', ip.str('ip')),
              ('Ports', ip.objs('ports').map((e) => '${e.integer('port')}/${e.str('protocol')}').join(', ')),
            ],
            mono: const {'Address'},
          ),
          for (final c in p.objs('containers')) ...[
            PageHeader(c.str('name')),
            FactsPanel([
              ('Image', c.obj('properties').str('image')),
              ('CPU', c.obj('properties').obj('resources').obj('requests').str('cpu')),
              ('Memory', '${c.obj('properties').obj('resources').obj('requests').str('memoryInGB')} GB'),
            ]),
            if (c.obj('properties').objs('environmentVariables').isNotEmpty) ...[
              const PageHeader('Variables'),
              PairsPanel({
                for (final e in c.obj('properties').objs('environmentVariables')) e.str('name'): e.str('value'),
              }),
            ],
          ],
        ],
      ),
    );
  }
}

class _NewInstance extends StatelessWidget {
  const _NewInstance({required this.system, required this.env, required this.base});

  final String system;
  final Env env;
  final String base;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'New container',
    submit: 'Create',
    fields: const [
      FieldSpec('name', label: 'Name', optional: false),
      FieldSpec('image', label: 'Image', hint: 'nginx:latest', optional: false),
      FieldSpec('subscription', label: 'Subscription', optional: false),
      FieldSpec('group', label: 'Resource group', optional: false),
      FieldSpec('location', label: 'Place', hint: 'westeurope', optional: false),
      FieldSpec('os', label: 'System', kind: FieldKind.choice, options: ['Linux', 'Windows'], fallback: 'Linux'),
      FieldSpec('ports', label: 'Ports', kind: FieldKind.list, item: portSpec),
      FieldSpec('public', label: 'Give it a public address', kind: FieldKind.boolean, fallback: true),
      FieldSpec('cpu', label: 'CPUs', kind: FieldKind.number, fallback: 1),
      FieldSpec('memory', label: 'Memory in GB', kind: FieldKind.number, fallback: 1),
      FieldSpec('env', label: 'Variables', multiline: true, secret: true, hint: 'KEY=value'),
    ],
    plan: FormPlan(
      note: 'Azure charges for it while it runs',
      pickers: {
        'subscription': (s) async => [
          for (final j
              in J
                  .of(await s.client.get('$base/subscriptions', query: const {'api-version': '2016-06-01'}))
                  .objs('value'))
            Choice(j.str('subscriptionId'), label: j.str('displayName')),
        ],
        'group': (s) async => [
          for (final j
              in J
                  .of(
                    await s.client.get(
                      '$base/subscriptions/${s['subscription'] ?? ''}/resourcegroups',
                      query: const {'api-version': '2018-02-01'},
                    ),
                  )
                  .objs('value'))
            Choice(j.str('name'), detail: j.str('location')),
        ],
      },
    ),
    onSubmit: (context, v) {
      String t(String k) => '${v[k] ?? ''}'.trim();
      final ports = [
        for (final raw in v['ports'] is List ? v['ports']! as List : const <Object?>[])
          if (parseProps('$raw', portSpec.parts) case final p)
            {'port': int.tryParse(p['container'] ?? '') ?? 0, 'protocol': (p['protocol'] ?? 'tcp').toUpperCase()},
      ];
      return runCall(
        context,
        system: system,
        verb: 'PUT',
        path:
            '$base/subscriptions/${t('subscription')}/resourceGroups/${t('group')}/providers/'
            'Microsoft.ContainerInstance/containerGroups/${t('name')}',
        values: {
          '@?api-version': '2018-04-01',
          'location': t('location'),
          'properties': {
            'osType': t('os').isEmpty ? 'Linux' : t('os'),
            'containers': [
              {
                'name': t('name'),
                'properties': {
                  'image': t('image'),
                  'ports': [
                    for (final p in ports) {'port': p['port']},
                  ],
                  'environmentVariables': [
                    for (final e in readPairs('${v['env'] ?? ''}').entries) {'name': e.key, 'value': e.value},
                  ],
                  'resources': {
                    'requests': {'cpu': num.tryParse(t('cpu')) ?? 1, 'memoryInGB': num.tryParse(t('memory')) ?? 1},
                  },
                },
              },
            ],
            if (ports.isNotEmpty) 'ipAddress': {'type': v['public'] == false ? 'Private' : 'Public', 'ports': ports},
          },
        },
        label: 'Create ${t('name')}',
        confirm: 'Azure charges for the container until it is removed',
        confirmLabel: 'Create',
        done: '${t('name')} is being made',
      );
    },
  );
}
