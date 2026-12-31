import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/stores.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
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
import 'container_screen.dart' show shortName, since;
import 'containers.dart';
import 'docker_screen.dart' show allContainers;
import 'files_screen.dart';
import 'models.dart';
import 'portainer_client.dart';

/// Volumes by whether a container uses them: Docker only says so by asking
/// for each apart.
const _unusedQuery = {'filters': '{"dangling":["true"]}'};

/// The volumes of an environment.
class VolumesView extends ConsumerStatefulWidget {
  const VolumesView({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  ConsumerState<VolumesView> createState() => _VolumesViewState();
}

class _VolumesViewState extends ConsumerState<VolumesView> {
  String _filter = '';
  bool _unused = false;

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env, path = env.docker('/volumes');
    final value = watchGet(ref, system, path);
    final spare = {
      for (final v in J.of(watchGet(ref, system, path, _unusedQuery).value).objs('Volumes')) v.str('Name'),
    };
    final access = watchAccess(ref, system);
    Future<void> refresh() => Future.wait([refreshGet(ref, system, path), refreshGet(ref, system, path, _unusedQuery)]);
    return Scaffold(
      floatingActionButton: access.can('POST', '/endpoints/{env}/docker/volumes/create')
          ? CreateButton(
              label: 'New volume',
              onPressed: () => openPage<void>(context, VolumeFormScreen(system: system, env: env)),
            )
          : null,
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, data) {
          final all = J.of(data).objs('Volumes')
            ..sort((a, b) {
              final named = shortName(a.str('Name')) == a.str('Name') ? 0 : 1;
              final other = shortName(b.str('Name')) == b.str('Name') ? 0 : 1;
              return named != other ? named - other : a.str('Name').compareTo(b.str('Name'));
            });
          final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
          final shown = [
            for (final v in all)
              if ((!_unused || spare.contains(v.str('Name'))) &&
                  words.every('${v.str('Name')} ${v.str('Driver')}'.toLowerCase().contains))
                v,
          ];
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: pagePadding,
              children: [
                ListFilterField(hint: 'Find a volume', onChanged: (v) => setState(() => _filter = v)),
                Row(
                  children: [
                    FilterChip(
                      showCheckmark: false,
                      label: Text('Unused ${spare.length}'),
                      selected: _unused,
                      onSelected: (v) => setState(() => _unused = v),
                    ),
                    const Spacer(),
                    if (spare.isNotEmpty && access.can('POST', '/endpoints/{env}/docker/volumes/prune'))
                      TextButton.icon(
                        onPressed: () => runCall(
                          context,
                          system: system,
                          verb: 'POST',
                          path: env.docker('/volumes/prune'),
                          values: const {'filters': '{"all":["true"]}'},
                          label: 'Remove unused volumes',
                          confirm:
                              'The data in these ${spare.length} is deleted for good, also of stacks that are stopped: '
                              '${spare.take(12).map(shortName).join(', ')}${spare.length > 12 ? ' and more' : ''}',
                          confirmLabel: 'Delete the data',
                          destructive: true,
                          typeToConfirm: env.name,
                          done: 'Unused volumes removed',
                        ),
                        icon: const Icon(Ic.trash2, size: 16),
                        label: const Text('Clean up'),
                      ),
                  ],
                ),
                const SizedBox(height: Space.x2),
                if (all.isEmpty) const NothingHere('No volumes'),
                if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
                if (shown.isNotEmpty)
                  LinkPanel([
                    for (final v in shown)
                      LinkRow(
                        Ic.hardDrive,
                        shortName(v.str('Name')),
                        () => openPage<void>(context, VolumeScreen(system: system, env: env, row: v)),
                        subtitle: dots([
                          v.str('Driver') == 'local' && v.obj('Options').str('type').isNotEmpty
                              ? v.obj('Options').str('type').toUpperCase()
                              : v.str('Driver'),
                          v.strMap('Labels')['com.docker.compose.project'] ??
                              v.strMap('Labels')['com.docker.stack.namespace'],
                          nodeOf(v),
                          if (spare.contains(v.str('Name'))) 'unused',
                        ]),
                      ),
                  ]),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The machine of a swarm something is on.
String nodeOf(J j) => j.obj('Portainer').obj('Agent').str('NodeName');
Map<String, Object?> atNode(J j) => {if (nodeOf(j).isNotEmpty) PortainerClient.nodeKey: nodeOf(j)};

/// A new volume: on the machine, or on a share of another one.
class VolumeFormScreen extends StatelessWidget {
  const VolumeFormScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'New volume',
    submit: 'Create',
    typeKey: 'where',
    place: env.place,
    preset: const {'where': 'local'},
    fields: [
      const FieldSpec('Name', label: 'Name', hint: 'data', help: 'Docker makes one up when empty'),
      const FieldSpec(
        'where',
        label: 'Where',
        kind: FieldKind.choice,
        optional: false,
        options: ['local', 'nfs', 'cifs', 'driver'],
        optionLabels: {
          'local': 'On the machine',
          'nfs': 'On an NFS share',
          'cifs': 'On a Windows (SMB) share',
          'driver': 'With another driver',
        },
      ),
      const FieldSpec('server', label: 'Server', hint: '192.168.1.5', types: ['nfs', 'cifs'], optional: false),
      const FieldSpec('path', label: 'Exported folder', hint: '/export/data', types: ['nfs'], optional: false),
      const FieldSpec('share', label: 'Share', hint: 'media/music', types: ['cifs'], optional: false),
      const FieldSpec(
        'nfsvers',
        label: 'NFS version',
        kind: FieldKind.choice,
        options: ['4', '4.1', '4.2', '3'],
        fallback: '4',
        types: ['nfs'],
      ),
      const FieldSpec(
        'vers',
        label: 'SMB version',
        kind: FieldKind.choice,
        options: ['3.0', '3.1.1', '2.1', '2.0'],
        fallback: '3.0',
        types: ['cifs'],
      ),
      const FieldSpec('username', label: 'User name', types: ['cifs']),
      const FieldSpec(
        'password',
        label: 'Password',
        types: ['cifs'],
        secret: true,
        help: 'Docker keeps it readable in the settings of the volume',
      ),
      const FieldSpec('Driver', label: 'Driver', format: 'docker-volume-driver', types: ['driver'], optional: false),
      const FieldSpec('options', label: 'Mount options', types: ['nfs', 'cifs'], hint: 'rw,noatime'),
      const FieldSpec(
        'driverOpts',
        label: 'Driver options',
        multiline: true,
        hint: 'key=value',
        types: ['local', 'driver'],
      ),
      const FieldSpec('labels', label: 'Labels', multiline: true, hint: 'key=value'),
      if (env.isAgent && env.isSwarm) const FieldSpec('node', label: 'Machine', format: 'docker-node'),
      ...accessFields(context, system),
    ],
    plan: const FormPlan(
      groups: [
        FormGroup('Volume', [
          'Name',
          'where',
          'server',
          'path',
          'share',
          'username',
          'password',
          'nfsvers',
          'vers',
          'Driver',
          'node',
        ]),
        accessGroup,
      ],
    ),
    onSubmit: (context, v) {
      String t(String k) => '${v[k] ?? ''}'.trim();
      final options = switch (t('where')) {
        'nfs' => {
          'type': 'nfs',
          'device': ':${t('path')}',
          'o': [
            'addr=${t('server')}',
            t('options').isEmpty ? 'rw,noatime,rsize=8192,wsize=8192,tcp,timeo=14' : t('options'),
            'nfsvers=${t('nfsvers').isEmpty ? '4' : t('nfsvers')}',
          ].join(','),
        },
        'cifs' => {
          'type': 'cifs',
          'device': '//${t('server')}/${t('share').replaceFirst(RegExp('^/+'), '')}',
          'o': [
            'addr=${t('server')}',
            if (t('username').isNotEmpty) 'username=${t('username')}' else 'guest',
            if (t('password').isNotEmpty) 'password=${t('password')}',
            'vers=${t('vers').isEmpty ? '3.0' : t('vers')}',
            if (t('options').isNotEmpty) t('options'),
          ].join(','),
        },
        _ => readPairs('${v['driverOpts'] ?? ''}'),
      };
      return runCall(
        context,
        system: system,
        verb: 'POST',
        path: env.docker('/volumes/create'),
        values: {
          if (t('Name').isNotEmpty) 'Name': t('Name'),
          'Driver': t('where') == 'driver' ? t('Driver') : 'local',
          'DriverOpts': options,
          'Labels': readPairs('${v['labels'] ?? ''}'),
          if (t('node').isNotEmpty) PortainerClient.nodeKey: t('node'),
          accessKey: accessOf(v),
        },
        label: 'Create ${t('Name').isEmpty ? 'a volume' : t('Name')}',
        done: 'Created',
      );
    },
  );
}

/// One volume: who uses it, its files and its settings.
class VolumeScreen extends ConsumerWidget {
  const VolumeScreen({super.key, required this.system, required this.env, required this.row});

  final String system;
  final Env env;
  final J row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = row.str('Name'), path = env.docker('/volumes/$name');
    final value = watchGet(ref, system, path, atNode(row));
    final j = value.hasValue ? J.of(value.value) : row;
    final boxes = [
      for (final b in jList(watchGet(ref, system, env.docker('/containers/json'), allContainers).value).map(Box.new))
        if (b.j.objs('Mounts').any((m) => m.str('Name') == name)) b,
    ];
    final access = watchAccess(ref, system);
    final can = access.can('DELETE', '/endpoints/{env}/docker/volumes/{name}');
    final options = {
      for (final e in j.strMap('Options').entries) e.key: e.value.replaceAll(RegExp('password=[^,]*'), 'password=••••'),
    };
    final browse =
        env.isAgent &&
        (access.may('admin') || env.j.obj('SecuritySettings').boolean('allowVolumeBrowserForRegularUsers'));
    return Scaffold(
      appBar: AppBar(
        title: Text(shortName(name), overflow: TextOverflow.ellipsis),
        actions: [
          if (can)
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
                  label: 'Remove ${shortName(name)}',
                  confirm: boxes.isEmpty
                      ? 'All data in it is deleted for good. There is no way back'
                      : 'Docker refuses while ${boxes.map((b) => b.name).join(', ')} '
                            '${boxes.length == 1 ? 'uses' : 'use'} it. Otherwise all data in it is deleted for good',
                  confirmLabel: 'Delete the data',
                  destructive: true,
                  typeToConfirm: name.length > 40 ? name.substring(0, 6) : name,
                  done: 'Removed',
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
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            Center(
              child: DrawingView(
                StoresDrawing([
                  StoreFigure(
                    name: shortName(name),
                    ok: true,
                    shared: const {'nfs', 'cifs'}.contains(j.strMap('Options')['type']),
                  ),
                ]),
                maxWidth: 200,
              ),
            ),
            if (browse)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x4),
                child: LinkPanel([
                  LinkRow(
                    Ic.folderOpen,
                    'Files',
                    () => openPage<void>(
                      context,
                      FilesScreen(system: system, env: env, title: shortName(name), volume: name, at: atNode(row)),
                    ),
                    subtitle: 'Open, edit, upload and delete',
                  ),
                ]),
              )
            else if (!env.isAgent)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.x4),
                child: Text(
                  'To see the files in it, this environment has to be connected through the Portainer agent',
                  style: context.text.bodySmall,
                ),
              ),
            FactsPanel(
              [
                ('Driver', j.str('Driver')),
                ('Folder', j.str('Mountpoint')),
                ('Created', since(j.str('CreatedAt'))),
                ('Machine', nodeOf(row)),
                ('Reach', j.str('Scope')),
              ],
              mono: const {'Folder'},
            ),
            const PageHeader('Used by'),
            if (boxes.isEmpty)
              Panel(child: Text('No container', style: context.text.bodySmall))
            else
              for (final b in boxes)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x2),
                  child: BoxTile(system: system, env: env, box: b),
                ),
            if (options.isNotEmpty) ...[const PageHeader('Options'), PairsPanel(options, hide: false)],
            if (j.strMap('Labels').isNotEmpty) ...[
              const PageHeader('Labels'),
              PairsPanel(j.strMap('Labels'), hide: false),
            ],
            const SizedBox(height: Space.x4),
            LinkPanel([
              ownershipRow(
                context,
                system: system,
                control: j.obj('Portainer').obj('ResourceControl'),
                resource: j.str('ResourceID', name),
                type: 3,
                name: shortName(name),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
