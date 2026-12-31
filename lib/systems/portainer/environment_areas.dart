import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../areas/area.dart';
import '../core/system_client.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_actions.dart';
import '../state/system_api.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import 'add_environment_screen.dart';
import 'models.dart';

/// What an administrator sets for one environment.
List<Entry> environmentEntries(Env env) => [
  PageEntry(
    'Settings',
    Ic.settings2,
    (s, p) => EnvironmentSettings(system: s, env: env),
    when: (a, p) => a.may('admin'),
    subtitle: 'Name, address, group and tags',
  ),
  if (env.isDocker)
    PageEntry(
      'What others may do',
      Ic.shieldCheck,
      (s, p) => SecuritySettings(system: s, env: env),
      when: (a, p) => a.may('admin'),
      subtitle: 'Limits for people who aren’t administrators',
    ),
  PageEntry(
    'Who may open it',
    Ic.users,
    (s, p) => PoliciesScreen(system: s, title: env.name, path: '/endpoints/${env.id}'),
    when: (a, p) => a.may('admin'),
  ),
  PageEntry(
    'Registries here',
    Ic.library,
    (s, p) => EnvironmentRegistries(system: s, env: env),
    when: (a, p) => a.may('admin'),
    subtitle: 'Who may use which registry in this environment',
  ),
  PageEntry(
    'Remove this environment',
    Ic.trash2,
    (s, p) => RemoveEnvironment(system: s, env: env),
    when: (a, p) => a.may('admin'),
  ),
];

/// Hands Portainer a certificate for reaching something. [folder] is the
/// ID of an environment, or `ldap`.
Future<void> sendTlsFile(SystemClient client, String folder, String which, String pem) =>
    client.sendForm('/upload/tls/$which', {'folder': folder}, files: {'file': ('$which.pem', utf8.encode('$pem\n'))});

/// Name, address and place of an environment.
class EnvironmentSettings extends StatelessWidget {
  const EnvironmentSettings({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) {
    final j = env.j, tls = j.obj('TLSConfig');
    // An edge agent calls in itself, and a socket has no address.
    final reachable = !env.isEdge && !env.isAzure && !j.str('URL').startsWith('unix://');
    return FieldsFormScreen(
      system: system,
      title: 'Settings of ${env.name}',
      submit: 'Save',
      fields: [
        const FieldSpec('Name', label: 'Name', optional: false),
        if (reachable) const FieldSpec('URL', label: 'Address', hint: 'tcp://192.168.1.10:9001', optional: false),
        const FieldSpec(
          'PublicURL',
          label: 'Public address',
          help: 'Where people reach published ports',
          hint: '192.168.1.10',
        ),
        const FieldSpec('GroupID', label: 'Group', format: 'environment-group'),
        const FieldSpec('TagIDs', label: 'Tags', kind: FieldKind.list, format: 'tag', item: FieldSpec('tag')),
        if (env.isEdge)
          const FieldSpec(
            'EdgeCheckinInterval',
            label: 'Calls in every so many seconds',
            kind: FieldKind.integer,
            help: '0 takes the setting of Portainer',
          ),
        if (env.isDocker && !env.isAgent && reachable) ...const [
          FieldSpec('TLS', label: 'Encrypted (TLS)', kind: FieldKind.boolean),
          FieldSpec('TLSSkipVerify', label: 'Skip the certificate check', kind: FieldKind.boolean),
          FieldSpec('ca', label: 'CA certificate', multiline: true, help: 'As text. The old one stays when empty'),
          FieldSpec('cert', label: 'Own certificate', multiline: true, help: 'Only together with its key'),
          FieldSpec('key', label: 'Its key', multiline: true, secret: true),
        ],
        if (env.isAzure) ...const [
          FieldSpec('AzureApplicationID', label: 'Application ID'),
          FieldSpec('AzureTenantID', label: 'Tenant ID'),
          FieldSpec('AzureAuthenticationKey', label: 'Key', secret: true, help: 'The old one stays when empty'),
        ],
      ],
      preset: {
        'Name': env.name,
        'URL': j.str('URL').contains('://') ? j.str('URL') : 'tcp://${j.str('URL')}',
        'PublicURL': j.str('PublicURL'),
        'GroupID': '${j.integer('GroupId')}',
        'TagIDs': j.strs('TagIds'),
        'EdgeCheckinInterval': '${j.integer('EdgeCheckinInterval')}',
        'TLS': tls.boolean('TLS'),
        'TLSSkipVerify': tls.boolean('TLSSkipVerify'),
        'AzureApplicationID': j.obj('AzureCredentials').str('ApplicationID'),
        'AzureTenantID': j.obj('AzureCredentials').str('TenantID'),
      },
      onSubmit: (context, v) async {
        String t(String k) => '${v[k] ?? ''}'.trim();
        if (t('cert').isEmpty != t('key').isEmpty) {
          showMessage(context, 'A certificate and its key belong together');
          return false;
        }
        final files = {
          for (final k in const ['ca', 'cert', 'key'])
            if (t(k).isNotEmpty) k: t(k),
        };
        if (files.isNotEmpty && v['TLS'] == true) {
          final sent = await runSystemAction(
            context,
            SystemAction(
              system: system,
              id: 'tls:${env.id}',
              label: 'Send the certificates',
              done: 'The certificates are there',
              run: (client) async {
                for (final e in files.entries) {
                  await sendTlsFile(client, '${env.id}', e.key, e.value);
                }
                return null;
              },
            ),
          );
          if (!sent || !context.mounted) return false;
        }
        return runCall(
          context,
          system: system,
          verb: 'PUT',
          path: '/endpoints/${env.id}',
          values: {
            'Name': v['Name'],
            if (reachable) 'URL': v['URL'],
            'PublicURL': v['PublicURL'] ?? '',
            'GroupID': int.tryParse('${v['GroupID'] ?? 1}') ?? 1,
            'TagIDs': [for (final t in v['TagIDs'] is List ? v['TagIDs']! as List : const <Object?>[]) int.parse('$t')],
            if (env.isEdge) 'EdgeCheckinInterval': int.tryParse('${v['EdgeCheckinInterval'] ?? 0}') ?? 0,
            if (env.isDocker && !env.isAgent && reachable) ...{
              'TLS': v['TLS'] == true,
              'TLSSkipVerify': v['TLSSkipVerify'] == true,
              'TLSSkipClientVerify': t('cert').isEmpty && (v['TLSSkipVerify'] == true || tls.str('TLSCert').isEmpty),
            },
            for (final k in ['AzureApplicationID', 'AzureTenantID', 'AzureAuthenticationKey'])
              if ('${v[k] ?? ''}'.isNotEmpty) k: v[k],
          },
          label: 'Change ${env.name}',
          done: 'Saved',
        );
      },
    );
  }
}

/// What people without administrator rights may do on a Docker environment.
class SecuritySettings extends StatelessWidget {
  const SecuritySettings({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  static const _allowed = {
    'allowBindMountsForRegularUsers': ('Use folders of the host', 'A folder of the host can lead to the whole machine'),
    'allowPrivilegedModeForRegularUsers': ('Full rights on the host', 'As good as giving them the machine'),
    'allowHostNamespaceForRegularUsers': ('See the processes of the host', ''),
    'allowDeviceMappingForRegularUsers': ('Use devices of the host', ''),
    'allowStackManagementForRegularUsers': ('Make and change stacks', ''),
    'allowContainerCapabilitiesForRegularUsers': ('Give containers more rights', ''),
    'allowSysctlSettingForRegularUsers': ('Change kernel settings', ''),
    'allowSecurityOptForRegularUsers': ('Set security options', ''),
  };

  @override
  Widget build(BuildContext context) {
    final now = env.j.obj('SecuritySettings');
    return FieldsFormScreen(
      system: system,
      title: 'What others may do',
      submit: 'Save',
      fields: [
        for (final e in _allowed.entries)
          FieldSpec(e.key, label: e.value.$1, help: e.value.$2, kind: FieldKind.boolean),
        if (env.isAgent) ...const [
          FieldSpec(
            'enableHostManagementFeatures',
            label: 'Manage the host',
            help: 'Shows its drives and devices, and lets administrators open every file on it',
            kind: FieldKind.boolean,
          ),
          FieldSpec(
            'allowVolumeBrowserForRegularUsers',
            label: 'Others may open the files in volumes',
            kind: FieldKind.boolean,
          ),
        ],
        const FieldSpec('enableGPUManagement', label: 'Show GPUs', kind: FieldKind.boolean),
      ],
      plan: FormPlan(
        groups: [
          FormGroup('People who aren’t administrators may', _allowed.keys.toList()),
          const FormGroup('Host', [
            'enableHostManagementFeatures',
            'allowVolumeBrowserForRegularUsers',
            'enableGPUManagement',
          ]),
        ],
      ),
      preset: {
        for (final k in [..._allowed.keys, 'enableHostManagementFeatures', 'allowVolumeBrowserForRegularUsers'])
          k: now.boolean(k),
        'enableGPUManagement': env.j.boolean('EnableGPUManagement'),
      },
      onSubmit: (context, v) => runCall(
        context,
        system: system,
        verb: 'PUT',
        path: '/endpoints/${env.id}/settings',
        values: {for (final e in v.entries) e.key: e.value == true},
        label: 'Change what others may do',
        done: 'Saved',
      ),
    );
  }
}

/// Who may open something: people and teams, as Portainer keeps them in
/// one map each that has to be sent whole.
class PoliciesScreen extends ConsumerWidget {
  const PoliciesScreen({super.key, required this.system, required this.title, required this.path, this.read});

  final String system;
  final String title;

  /// Where the maps are written, and read unless [read] says otherwise.
  final String path;
  final J? read;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = read == null ? watchGet(ref, system, path) : AsyncData<dynamic>(read!.raw);
    return SystemBody(
      system: system,
      value: value,
      onRetry: () => refreshGet(ref, system, path),
      loading: Scaffold(appBar: AppBar(title: const Text('Who may open it'))),
      builder: (context, data) {
        final j = J.of(data);
        final users = j.obj('UserAccessPolicies').raw, teams = j.obj('TeamAccessPolicies').raw;
        return FieldsFormScreen(
          system: system,
          title: 'Who may open $title',
          submit: 'Save',
          fields: const [
            FieldSpec('users', label: 'People', kind: FieldKind.list, format: 'user'),
            FieldSpec('teams', label: 'Teams', kind: FieldKind.list, format: 'team'),
          ],
          preset: {'users': users.keys.toList(), 'teams': teams.keys.toList()},
          plan: const FormPlan(
            note:
                'Administrators can open everything. The others only see what was made by or for them in there. '
                'Someone who is signed in now has to sign in again to notice a change',
          ),
          onSubmit: (context, v) {
            Map<String, Object?> policies(String k, Map<String, dynamic> old) => {
              for (final id in v[k] is List ? v[k]! as List : const <Object?>[]) '$id': old['$id'] ?? {'RoleId': 3},
            };
            return runCall(
              context,
              system: system,
              verb: 'PUT',
              path: path,
              values: {'UserAccessPolicies': policies('users', users), 'TeamAccessPolicies': policies('teams', teams)},
              label: 'Change who may open $title',
              done: 'Saved',
            );
          },
        );
      },
    );
  }
}

/// The registries an environment can use, and who may use each there.
class EnvironmentRegistries extends ConsumerWidget {
  const EnvironmentRegistries({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/endpoints/${env.id}/registries';
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(title: const Text('Registries here')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = jList(data).where((r) => r.integer('Id') > 0).toList();
          return ListView(
            padding: pagePadding,
            children: [
              if (all.isEmpty)
                const NothingHere('No registries', message: 'Add one under Manage, then say here who may use it'),
              if (all.isNotEmpty)
                LinkPanel([
                  for (final r in all)
                    LinkRow(Ic.library, r.str('Name'), () {
                      final here = r.obj('RegistryAccesses').obj('${env.id}');
                      openPage<void>(
                        context,
                        env.isKube
                            ? RegistryNamespaces(system: system, env: env, registry: r)
                            : PoliciesScreen(
                                system: system,
                                title: r.str('Name'),
                                path: '$path/${r.integer('Id')}',
                                read: here,
                              ),
                      );
                    }, subtitle: r.str('URL')),
                ]),
            ],
          );
        },
      ),
    );
  }
}

/// In Kubernetes a registry belongs to namespaces, not to people.
class RegistryNamespaces extends StatelessWidget {
  const RegistryNamespaces({super.key, required this.system, required this.env, required this.registry});

  final String system;
  final Env env;
  final J registry;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: registry.str('Name'),
    submit: 'Save',
    place: env.place,
    fields: const [
      FieldSpec('namespaces', label: 'Namespaces that may use it', kind: FieldKind.list, format: 'kube-namespace'),
    ],
    preset: {'namespaces': registry.obj('RegistryAccesses').obj('${env.id}').strs('Namespaces')},
    plan: const FormPlan(note: 'Portainer keeps its login as a secret in each of them'),
    onSubmit: (context, v) => runCall(
      context,
      system: system,
      verb: 'PUT',
      path: '/endpoints/${env.id}/registries/${registry.integer('Id')}',
      values: {'Namespaces': v['namespaces'] ?? const <String>[]},
      label: 'Change where ${registry.str('Name')} can be used',
      done: 'Saved',
    ),
  );
}

/// Takes an environment out of Portainer.
class RemoveEnvironment extends ConsumerWidget {
  const RemoveEnvironment({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text('Remove ${env.name}')),
    body: ListView(
      padding: pagePadding,
      children: [
        Text(
          'Portainer forgets this environment, who may open it, and the files and variables of its stacks. '
          'Everything that runs there keeps running, and its data stays.',
          style: context.text.bodyMedium,
        ),
        const SizedBox(height: Space.x4),
        if (env.isEdge) ...[
          OutlinedButton(
            onPressed: () => openPage<void>(context, EdgeCommandScreen(system: system, env: env)),
            child: const Text('Show how its agent is started'),
          ),
          const SizedBox(height: Space.x2),
          OutlinedButton(
            onPressed: () => runCall(
              context,
              system: system,
              verb: 'DELETE',
              path: '/endpoints/${env.id}/association',
              label: 'Forget which agent it is',
              confirm:
                  'The environment waits for an agent again. An agent started with the same key can take its place',
              confirmLabel: 'Forget',
              destructive: true,
              done: 'It waits for an agent now',
            ),
            child: const Text('Forget which agent it is'),
          ),
          const SizedBox(height: Space.x2),
        ],
        FilledButton(
          onPressed: () async {
            final ok = await runSystemAction(
              context,
              SystemAction(
                system: system,
                id: 'forget:${env.id}',
                label: 'Remove ${env.name}',
                confirm: 'Portainer forgets it. What runs there is not touched',
                confirmLabel: 'Remove',
                destructive: true,
                typeToConfirm: env.name,
                done: '${env.name} is removed',
                run: (client) async {
                  await client.delete('/endpoints/${env.id}');
                  return null;
                },
              ),
            );
            // Its own pages are gone with it.
            if (ok && context.mounted) {
              Navigator.of(context)
                ..pop()
                ..pop();
            }
          },
          child: const Text('Remove'),
        ),
      ],
    ),
  );
}
