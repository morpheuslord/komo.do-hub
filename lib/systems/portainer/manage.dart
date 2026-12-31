import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/status.dart';
import '../areas/api_browser.dart';
import '../areas/area.dart';
import '../areas/area_screens.dart' show showSecret;
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_actions.dart';
import '../state/system_api.dart';
import '../state/system_data.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/session_access.dart';
import 'edge.dart';
import 'environment_areas.dart' show PoliciesScreen;
import 'models.dart';
import 'portainer_settings.dart';
import 'templates.dart' show plainText;

/// Everything about Portainer itself that the account may see.
List<(String, List<Entry>)> manageGroups(SystemAccess access) {
  bool admin(SystemAccess a, Place p) => a.may('admin');
  return [
    (
      'People',
      [
        PageEntry('Users', Ic.user, (s, p) => UsersScreen(system: s), when: admin),
        PageEntry('Teams', Ic.users, (s, p) => TeamsScreen(system: s), reads: '/teams'),
      ],
    ),
    (
      'Where things run and come from',
      [
        PageEntry(
          'Registries',
          Ic.library,
          (s, p) => RegistriesScreen(system: s),
          when: admin,
          subtitle: 'Where images come from, with their logins',
        ),
        Area(
          'Environment groups',
          Ic.folders,
          '/endpoint_groups',
          subtitle: 'To give people access to several at once',
          name: (j) => j.str('Name'),
          idOf: (j) => '${j.integer('Id')}',
          line: (j) => j.str('Description'),
          when: admin,
          query: const {'size': true},
          create: _groupPlan,
          edit: _groupPlan,
          createLabel: 'New group',
          reads: false,
          whole: true,
          editInitial: (j) => {'Name': j.str('Name'), 'Description': j.str('Description'), 'TagIDs': j.strs('TagIds')},
          deleteText: (j) => 'Its environments go to “Unassigned”. Access that people got through the group ends',
          shown: {'TagIds': (v, _) => '', 'UserAccessPolicies': (v, _) => '', 'TeamAccessPolicies': (v, _) => ''},
          hidden: const {'Id', 'AuthorizedUsers', 'AuthorizedTeams', 'Labels', 'Tags', 'TypeInfo'},
          children: [
            PageEntry(
              'Who may open them',
              Ic.users,
              (s, p) => PoliciesScreen(system: s, title: 'the group', path: '/endpoint_groups/${p['id']}'),
            ),
            PageEntry(
              'Environments in it',
              Ic.server,
              (s, p) => _GroupMembers(system: s, group: int.tryParse(p['id'] ?? '') ?? 0),
            ),
          ],
        ),
        PageEntry(
          'Group and tags of several',
          Ic.listChecks,
          (s, p) => _Relations(system: s),
          when: admin,
          subtitle: 'For many environments at once',
        ),
        Area(
          'Tags',
          Ic.tag,
          '/tags',
          name: (j) => j.str('Name'),
          idOf: (j) => '${j.integer('ID')}',
          item: '/tags/{id}',
          reads: false,
          edits: false,
          when: admin,
          create: const FormPlan(),
          createLabel: 'New tag',
          hidden: const {'ID', 'Endpoints', 'EndpointGroups'},
          deleteText: (j) =>
              'It is taken off every environment and group. An edge group that goes by it can change, and with it '
              'what is deployed where',
        ),
      ],
    ),
    (
      'Git',
      [
        PageEntry(
          'Sources',
          Ic.gitBranch,
          (s, p) => SourcesScreen(system: s),
          reads: '/gitops/sources',
          subtitle: 'Repositories that stacks come from',
        ),
        PageEntry(
          'Workflows',
          Ic.workflow,
          (s, p) => WorkflowsScreen(system: s),
          reads: '/gitops/workflows',
          subtitle: 'What is deployed from git, and whether it is current',
        ),
      ],
    ),
    (
      'Far away machines',
      [
        PageEntry(
          'Edge compute',
          Ic.radioTower,
          (s, p) => EdgeScreen(system: s),
          when: admin,
          subtitle: 'Stacks and jobs for many machines behind a firewall',
        ),
      ],
    ),
    (
      'Portainer',
      [
        PageEntry('General settings', Ic.settings2, (s, p) => GeneralSettings(system: s), when: admin),
        PageEntry(
          'How people sign in',
          Ic.logIn,
          (s, p) => SignInSettings(system: s),
          when: admin,
          subtitle: 'Own accounts, LDAP, Active Directory or OAuth',
        ),
        PageEntry('Certificate', Ic.badgeCheck, (s, p) => CertificateSettings(system: s), when: admin),
        PageEntry(
          'Backup',
          Ic.archive,
          (s, p) => BackupScreen(system: s),
          when: admin,
          subtitle: 'Save Portainer’s own settings to this phone',
        ),
        PageEntry('Version', Ic.info, (s, p) => VersionScreen(system: s)),
        PageEntry('News from Portainer', Ic.megaphone, (s, p) => NewsScreen(system: s), reads: '/motd'),
      ],
    ),
    (
      'Your account',
      [
        PageEntry('Password', Ic.keyRound, (s, p) => PasswordScreen(system: s)),
        PageEntry(
          'Access tokens',
          Ic.ticket,
          (s, p) => TokensScreen(system: s),
          subtitle: 'For programs that sign in as you, like this app',
        ),
        PageEntry(
          'Helm repositories',
          Ic.package,
          (s, p) => HelmRepositories(system: s),
          subtitle: 'Yours, beside the one Portainer is set to',
        ),
      ],
    ),
    ('Everything else', [PageEntry('All functions', Ic.braces, (s, p) => ApiBrowserScreen(system: s))]),
  ];
}

final _groupPlan = FormPlan(
  groups: const [
    FormGroup('', ['Name', 'Description', 'TagIDs']),
  ],
  hidden: const {'AssociatedEndpoints', 'UserAccessPolicies', 'TeamAccessPolicies'},
  tweaks: {
    'Name': (f) => f.copyWith(label: 'Name', help: ''),
    'Description': (f) => f.copyWith(label: 'Description', help: ''),
    'TagIDs': (f) => f.copyWith(label: 'Tags', help: '', format: 'tag'),
  },
);

int _id(J j) => j.integer('Id');

/// A list with a button to add and rows that lead on.
class PlainList extends ConsumerWidget {
  const PlainList({
    super.key,
    required this.system,
    required this.title,
    required this.path,
    required this.row,
    this.query = const {},
    this.add,
    this.addLabel = 'Add',
    this.empty = 'None yet',
    this.about,
    this.listOf,
    this.order,
  });

  final String system;
  final String title;
  final String path;
  final Map<String, Object?> query;
  final LinkRow Function(BuildContext context, J j) row;
  final void Function(BuildContext context)? add;
  final String addLabel;
  final String empty;
  final String? about;
  final List<J> Function(Object? answer)? listOf;
  final String Function(J j)? order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, path, query);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      floatingActionButton: add == null ? null : CreateButton(label: addLabel, onPressed: () => add!(context)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, data) {
          final all = listOf?.call(data) ?? jList(data);
          if (order != null) all.sort((a, b) => order!(a).toLowerCase().compareTo(order!(b).toLowerCase()));
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path, query),
            child: ListView(
              padding: pagePadding,
              children: [
                if (about != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x3),
                    child: Text(about!, style: context.text.bodySmall),
                  ),
                if (all.isEmpty) NothingHere(empty),
                if (all.isNotEmpty) LinkPanel([for (final j in all) row(context, j)]),
              ],
            ),
          );
        },
      ),
    );
  }
}

// People --------------------------------------------------------------------

/// Everyone with an account.
class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outside = J.of(watchGet(ref, system, '/settings/public').value).integer('AuthenticationMethod', 1) != 1;
    return PlainList(
      system: system,
      title: 'Users',
      path: '/users',
      order: (j) => j.str('Username'),
      addLabel: 'New user',
      add: (context) => openPage<void>(
        context,
        FieldsFormScreen(
          system: system,
          title: 'New user',
          fields: [
            const FieldSpec('Username', label: 'User name', optional: false),
            if (!outside) const FieldSpec('Password', label: 'Password', secret: true, optional: false),
            const FieldSpec('admin', label: 'Administrator', kind: FieldKind.boolean, help: 'May do everything'),
            const FieldSpec('teams', label: 'Teams', kind: FieldKind.list, format: 'team'),
          ],
          plan: FormPlan(note: outside ? 'The password is the one of your LDAP or OAuth login' : null),
          onSubmit: (context, v) async {
            var id = 0;
            final ok = await runCall(
              context,
              system: system,
              verb: 'POST',
              path: '/users',
              values: {
                'Username': v['Username'],
                if (!outside) 'Password': v['Password'],
                'Role': v['admin'] == true ? 1 : 2,
              },
              label: 'Add ${v['Username']}',
              done: '${v['Username']} is added',
              onAnswer: (a) => id = _id(J.of(a)),
            );
            if (!ok) return false;
            for (final t in v['teams'] is List ? v['teams']! as List : const <Object?>[]) {
              if (!context.mounted) return true;
              await runCall(
                context,
                system: system,
                verb: 'POST',
                path: '/team_memberships',
                values: {'UserID': id, 'TeamID': int.tryParse('$t') ?? 0, 'Role': 2},
                label: 'Put ${v['Username']} in the team',
                done: '${v['Username']} is added',
              );
            }
            return true;
          },
        ),
      ),
      row: (context, j) => LinkRow(
        j.integer('Role') == 1 ? Ic.userStar : Ic.user,
        j.str('Username'),
        () => openPage<void>(context, _UserScreen(system: system, first: j)),
        subtitle: j.integer('Role') == 1 ? 'Administrator' : null,
      ),
    );
  }
}

class _UserScreen extends ConsumerWidget {
  const _UserScreen({required this.system, required this.first});

  final String system;
  final J first;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = _id(first), path = '/users/$id';
    final value = watchGet(ref, system, path);
    final u = value.hasValue ? J.of(value.value) : first;
    final name = u.str('Username'), admin = u.integer('Role') == 1;
    final teams = {for (final t in jList(watchGet(ref, system, '/teams').value)) _id(t): t.str('Name')};
    final member = jList(watchGet(ref, system, '$path/memberships').value);
    final reach = jList(watchGet(ref, system, '$path/effective-access').value);
    final own = watchGet(ref, system, '/settings/public');
    final inside = J.of(own.value).integer('AuthenticationMethod', 1) == 1 || id == 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          // The first account can't be removed.
          if (id != 1)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await runCall(
                  context,
                  system: system,
                  verb: 'DELETE',
                  path: path,
                  label: 'Remove $name',
                  confirm:
                      'The account, its tokens and what it may use are deleted. Containers and stacks it made stay, '
                      'but stacks that redeploy from git in its name stop doing so',
                  confirmLabel: 'Remove',
                  destructive: true,
                  typeToConfirm: name,
                  done: '$name is removed',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            FactsPanel([('Kind', admin ? 'Administrator: may do everything' : 'Ordinary account')]),
            const SizedBox(height: Space.x4),
            LinkPanel([
              LinkRow(Ic.pencil, 'Rename', () async {
                final to = await askText(context, title: 'Rename $name', initial: name, action: 'Rename');
                if (to == null || to.isEmpty || to == name || !context.mounted) return;
                await runCall(
                  context,
                  system: system,
                  verb: 'PUT',
                  path: path,
                  values: {'Username': to},
                  label: 'Rename $name',
                  done: 'Renamed to $to',
                );
              }),
              if (id != 1)
                LinkRow(
                  Ic.userStar,
                  admin ? 'Take administrator rights away' : 'Make an administrator',
                  () => runCall(
                    context,
                    system: system,
                    verb: 'PUT',
                    path: path,
                    values: {'Role': admin ? 2 : 1},
                    label: admin ? 'Take the rights of $name away' : 'Make $name an administrator',
                    confirm: admin
                        ? '$name only sees what is shared with them from now on, and has to sign in again'
                        : '$name may do everything in every environment, and has to sign in again',
                    confirmLabel: admin ? 'Take away' : 'Make administrator',
                    destructive: true,
                    done: 'Changed',
                  ),
                ),
              if (inside)
                LinkRow(
                  Ic.keyRound,
                  'Set a new password',
                  () => openPage<void>(
                    context,
                    FieldsFormScreen(
                      system: system,
                      title: 'New password for $name',
                      submit: 'Set',
                      fields: const [FieldSpec('NewPassword', label: 'New password', secret: true, optional: false)],
                      plan: const FormPlan(note: 'They are signed out everywhere. Access tokens keep working'),
                      onSubmit: (context, v) => runCall(
                        context,
                        system: system,
                        verb: 'PUT',
                        path: path,
                        values: v,
                        label: 'Set a password for $name',
                        done: 'The new password works now',
                      ),
                    ),
                  ),
                ),
            ]),
            PageHeader(
              'Teams',
              trailing: TextButton(
                onPressed: () => openPage<void>(
                  context,
                  FieldsFormScreen(
                    system: system,
                    title: 'Add $name to a team',
                    fields: const [
                      FieldSpec('TeamID', label: 'Team', format: 'team', optional: false),
                      FieldSpec('lead', label: 'Leads it', kind: FieldKind.boolean),
                    ],
                    onSubmit: (context, v) => runCall(
                      context,
                      system: system,
                      verb: 'POST',
                      path: '/team_memberships',
                      values: {
                        'UserID': id,
                        'TeamID': int.tryParse('${v['TeamID']}') ?? 0,
                        'Role': v['lead'] == true ? 1 : 2,
                      },
                      label: 'Add $name to the team',
                      done: '$name is in the team',
                    ),
                  ),
                ),
                child: const Text('Add'),
              ),
            ),
            if (member.isEmpty)
              const NothingHere('In no team')
            else
              LinkPanel([
                for (final m in member)
                  LinkRow(
                    Ic.users,
                    teams[m.integer('TeamID')] ?? 'Team ${m.integer('TeamID')}',
                    () => openPage<void>(
                      context,
                      TeamScreen(system: system, id: m.integer('TeamID'), name: teams[m.integer('TeamID')] ?? ''),
                    ),
                    subtitle: m.integer('Role') == 1 ? 'Leads it' : null,
                  ),
              ]),
            if (reach.isNotEmpty) ...[
              const PageHeader('May open'),
              FactsPanel([
                for (final r in reach)
                  (
                    r.str('EndpointName', r.str('endpointName')),
                    dots([r.str('RoleName', r.str('roleName')), r.str('AccessLocation', r.str('accessLocation'))]),
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}

/// Teams of people.
class TeamsScreen extends ConsumerWidget {
  const TeamsScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admin = watchAccess(ref, system).may('admin');
    return PlainList(
      system: system,
      title: 'Teams',
      path: '/teams',
      order: (j) => j.str('Name'),
      addLabel: 'New team',
      add: !admin
          ? null
          : (context) => openPage<void>(
              context,
              FieldsFormScreen(
                system: system,
                title: 'New team',
                fields: const [
                  FieldSpec('Name', label: 'Name', optional: false),
                  FieldSpec(
                    'TeamLeaders',
                    label: 'Leaders',
                    kind: FieldKind.list,
                    format: 'user',
                    help: 'They may add and remove members',
                  ),
                ],
                onSubmit: (context, v) => runCall(
                  context,
                  system: system,
                  verb: 'POST',
                  path: '/teams',
                  values: {
                    'Name': v['Name'],
                    'TeamLeaders': [
                      for (final l in v['TeamLeaders'] is List ? v['TeamLeaders']! as List : const <Object?>[])
                        int.tryParse('$l') ?? 0,
                    ],
                  },
                  label: 'Add ${v['Name']}',
                  done: '${v['Name']} is added',
                ),
              ),
            ),
      row: (context, j) => LinkRow(
        Ic.users,
        j.str('Name'),
        () => openPage<void>(context, TeamScreen(system: system, id: _id(j), name: j.str('Name'))),
      ),
    );
  }
}

/// One team and who is in it.
class TeamScreen extends ConsumerWidget {
  const TeamScreen({super.key, required this.system, required this.id, required this.name});

  final String system;
  final int id;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/teams/$id/memberships';
    final value = watchGet(ref, system, path);
    final admin = watchAccess(ref, system).may('admin');
    final users = {for (final u in jList(watchGet(ref, system, '/users').value)) _id(u): u.str('Username')};
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          if (admin) ...[
            IconButton(
              tooltip: 'Rename',
              icon: const Icon(Ic.pencil, size: 20),
              onPressed: () async {
                final to = await askText(context, title: 'Rename $name', initial: name, action: 'Rename');
                if (to == null || to.isEmpty || to == name || !context.mounted) return;
                final ok = await runCall(
                  context,
                  system: system,
                  verb: 'PUT',
                  path: '/teams/$id',
                  values: {'Name': to},
                  label: 'Rename $name',
                  done: 'Renamed to $to',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
            ),
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await runCall(
                  context,
                  system: system,
                  verb: 'DELETE',
                  path: '/teams/$id',
                  label: 'Remove $name',
                  confirm: 'Its members lose what only the team may use. Their accounts stay',
                  confirmLabel: 'Remove',
                  destructive: true,
                  typeToConfirm: name,
                  done: '$name is removed',
                );
                if (ok && context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ],
      ),
      floatingActionButton: CreateButton(
        label: 'Add someone',
        onPressed: () => openPage<void>(
          context,
          FieldsFormScreen(
            system: system,
            title: 'Add to $name',
            fields: const [
              FieldSpec('UserID', label: 'Who', format: 'user', optional: false),
              FieldSpec('lead', label: 'Leads the team', kind: FieldKind.boolean),
            ],
            onSubmit: (context, v) => runCall(
              context,
              system: system,
              verb: 'POST',
              path: '/team_memberships',
              values: {'UserID': int.tryParse('${v['UserID']}') ?? 0, 'TeamID': id, 'Role': v['lead'] == true ? 1 : 2},
              label: 'Add to $name',
              done: 'Added',
            ),
          ),
        ),
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = jList(data);
          return ListView(
            padding: pagePadding,
            children: [
              if (all.isEmpty) const NothingHere('Nobody yet'),
              if (all.isNotEmpty)
                LinkPanel([
                  for (final m in all)
                    LinkRow(
                      Ic.user,
                      users[m.integer('UserID')] ?? 'User ${m.integer('UserID')}',
                      () => _member(context, m, users[m.integer('UserID')] ?? 'this person'),
                      subtitle: m.integer('Role') == 1 ? 'Leads the team' : null,
                    ),
                ]),
            ],
          );
        },
      ),
    );
  }

  Future<void> _member(BuildContext context, J m, String who) async {
    final leads = m.integer('Role') == 1;
    final what = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(who),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('role'),
            child: Text(leads ? 'Make an ordinary member' : 'Make a leader'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('out'),
            child: const Text('Take out of the team'),
          ),
        ],
      ),
    );
    if (what == null || !context.mounted) return;
    await runCall(
      context,
      system: system,
      verb: what == 'out' ? 'DELETE' : 'PUT',
      path: '/team_memberships/${_id(m)}',
      values: what == 'out' ? const {} : {'UserID': m.integer('UserID'), 'TeamID': id, 'Role': leads ? 2 : 1},
      label: what == 'out' ? 'Take $who out of $name' : 'Change $who',
      done: 'Changed',
    );
  }
}

/// Which environments a group has.
class _GroupMembers extends ConsumerWidget {
  const _GroupMembers({required this.system, required this.group});

  final String system;
  final int group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const query = {'excludeSnapshots': true};
    final value = watchGet(ref, system, '/endpoints', query);
    return Scaffold(
      appBar: AppBar(title: const Text('Environments in it')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/endpoints', query),
        builder: (context, data) {
          final all = jList(data).map(Env.new).toList()..sort((a, b) => a.name.compareTo(b.name));
          return ListView(
            padding: pagePadding,
            children: [
              if (all.isEmpty) const NothingHere('No environments'),
              if (all.isNotEmpty)
                SwitchesPanel(
                  rows: [
                    for (final e in all)
                      SwitchRow(
                        e.name,
                        e.j.integer('GroupId') == group,
                        // “Unassigned” is where they go when they leave.
                        (on) => on || group != 1
                            ? runCall(
                                context,
                                system: system,
                                verb: on ? 'PUT' : 'DELETE',
                                path: '/endpoint_groups/$group/endpoints/${e.id}',
                                label: on ? 'Put ${e.name} in the group' : 'Take ${e.name} out',
                                done: 'Changed',
                              )
                            : showMessage(context, 'Put it in another group instead'),
                        subtitle: e.kind,
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

// Registries ----------------------------------------------------------------

const _registryKinds = {
  '6': 'Docker Hub',
  '3': 'Any other registry',
  '4': 'GitLab',
  '7': 'AWS ECR',
  '2': 'Azure',
  '1': 'Quay.io',
  '5': 'ProGet',
};

/// Where images come from.
class RegistriesScreen extends StatelessWidget {
  const RegistriesScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => PlainList(
    system: system,
    title: 'Registries',
    path: '/registries',
    order: (j) => j.str('Name'),
    addLabel: 'Add registry',
    about: 'Docker Hub can be used without adding it. Who may use the others is set in each environment',
    add: (context) => openPage<void>(context, RegistryForm(system: system)),
    row: (context, j) => LinkRow(
      Ic.library,
      j.str('Name'),
      () => openPage<void>(context, RegistryForm(system: system, registry: j)),
      subtitle: dots([
        _registryKinds['${j.integer('Type')}'],
        j.str('URL'),
        if (j.boolean('Authentication')) j.str('Username') else 'no login',
      ]),
    ),
  );
}

/// Adds or changes a registry, and tries its login before it is saved.
class RegistryForm extends ConsumerWidget {
  const RegistryForm({super.key, required this.system, this.registry});

  final String system;
  final J? registry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = registry, name = r?.str('Name') ?? '';
    const others = ['1', '2', '3', '4', '5', '7'];
    return FieldsFormScreen(
      system: system,
      title: r == null ? 'Add a registry' : name,
      submit: r == null ? 'Add' : 'Save',
      typeKey: 'Type',
      fields: [
        FieldSpec(
          'Type',
          label: 'Kind',
          kind: FieldKind.choice,
          optional: false,
          readOnly: r != null,
          options: _registryKinds.keys.toList(),
          optionLabels: _registryKinds,
        ),
        const FieldSpec('Name', label: 'Name', optional: false),
        const FieldSpec('URL', label: 'Address', hint: 'registry.example.com', types: others, optional: false),
        const FieldSpec('BaseURL', label: 'Address of ProGet', types: ['5'], optional: false),
        const FieldSpec('Region', label: 'Region', hint: 'eu-central-1', types: ['7']),
        const FieldSpec('InstanceURL', label: 'GitLab’s address', hint: 'https://gitlab.com', types: ['4']),
        const FieldSpec('ProjectPath', label: 'Project', hint: 'team/app', types: ['4']),
        const FieldSpec('ProjectId', label: 'Project number', kind: FieldKind.integer, types: ['4']),
        const FieldSpec('Organisation', label: 'Organisation', types: ['1'], help: 'Your own space when empty'),
        const FieldSpec('Username', label: 'User name or access key', help: 'None when it needs no login'),
        FieldSpec(
          'Password',
          label: 'Password or token',
          secret: true,
          help: r == null ? '' : 'The old one stays when empty',
        ),
        const FieldSpec('TLS', label: 'Encrypted (TLS)', kind: FieldKind.boolean, types: ['3'], fallback: true),
      ],
      preset: r == null
          ? const {'Type': '6', 'TLS': true}
          : {
              'Type': '${r.integer('Type')}',
              'Name': name,
              'URL': r.str('URL'),
              'BaseURL': r.str('BaseURL'),
              'Region': r.obj('Ecr').str('Region'),
              'InstanceURL': r.obj('Gitlab').str('InstanceURL'),
              'ProjectPath': r.obj('Gitlab').str('ProjectPath'),
              if (r.obj('Gitlab').integer('ProjectId') > 0) 'ProjectId': '${r.obj('Gitlab').integer('ProjectId')}',
              'Organisation': r.obj('Quay').str('OrganisationName'),
              'Username': r.str('Username'),
            },
      actions: [
        if (r != null)
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: '/registries/${_id(r)}',
                label: 'Remove $name',
                confirm:
                    'Its login is deleted, so no environment can get new images from it. Images that are there '
                    'already stay',
                confirmLabel: 'Remove',
                destructive: true,
                done: '$name is removed',
              );
              if (ok && context.mounted) Navigator.of(context).pop();
            },
          ),
      ],
      onSubmit: (context, v) async {
        String t(String k) => '${v[k] ?? ''}'.trim();
        final type = int.tryParse(t('Type')) ?? r?.integer('Type') ?? 3;
        final url = type == 6
            ? 'docker.io'
            : t('URL').replaceFirst(RegExp('^https?://'), '').replaceFirst(RegExp(r'/+$'), '');
        if (t('Username').isNotEmpty && t('Password').isNotEmpty) {
          final problem = await _try(ref, type, url, t('Username'), t('Password'), v['TLS'] != false);
          if (!context.mounted) return false;
          if (problem != null &&
              !await confirmAction(
                context,
                title: 'The login didn’t work',
                message: '$problem. Save it anyway?',
                confirmLabel: 'Save anyway',
              )) {
            return false;
          }
          if (!context.mounted) return false;
        }
        return runCall(
          context,
          system: system,
          verb: r == null ? 'POST' : 'PUT',
          path: r == null ? '/registries' : '/registries/${_id(r)}',
          values: {
            if (r == null) 'Type': '$type',
            'Name': t('Name'),
            'URL': url,
            'Authentication': t('Username').isNotEmpty,
            'Username': t('Username'),
            if (t('Password').isNotEmpty) 'Password': t('Password'),
            if (type == 5) 'BaseURL': t('BaseURL'),
            if (type == 7) 'Ecr': {'Region': t('Region')},
            if (type == 1)
              'Quay': {'UseOrganisation': t('Organisation').isNotEmpty, 'OrganisationName': t('Organisation')},
            if (type == 4 && r == null)
              'Gitlab': {
                'ProjectId': int.tryParse(t('ProjectId')) ?? 0,
                'InstanceURL': t('InstanceURL').isEmpty ? 'https://gitlab.com' : t('InstanceURL'),
                'ProjectPath': t('ProjectPath'),
              },
            if (type == 3 && r == null) 'TLS': v['TLS'] != false,
          },
          label: 'Save ${t('Name')}',
          done: '${t('Name')} is saved',
        );
      },
    );
  }

  /// What is wrong with a login, or null when it works or can't be tried.
  Future<String?> _try(WidgetRef ref, int type, String url, String user, String password, bool tls) async {
    // Those give out a password of their own first.
    if (type == 7 || type == 4) return null;
    try {
      final client = await ref.read(systemClientProvider(system).future);
      final got = J.of(
        await client.post(
          '/registries/ping',
          body: {'Type': type, 'URL': url, 'Username': user, 'Password': password, 'TLS': tls},
        ),
      );
      return got.boolean('success', true) ? null : got.str('message', 'The registry refused it');
    } on SystemException catch (e) {
      return e is ServerException && e.status == 404 ? null : e.message;
    }
  }
}

// Git -----------------------------------------------------------------------

(String, Tone) _gitState(String s) => switch (s.toLowerCase()) {
  'healthy' => ('Current', Tone.success),
  'syncing' => ('Updating', Tone.busy),
  'error' => ('Failed', Tone.danger),
  'paused' => ('Paused', Tone.idle),
  _ => ('Not checked yet', Tone.idle),
};

/// Repositories that stacks come from.
class SourcesScreen extends StatelessWidget {
  const SourcesScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => PlainList(
    system: system,
    title: 'Sources',
    path: '/gitops/sources',
    addLabel: 'Add source',
    empty: 'No repositories yet',
    about: 'A source is a git repository with its login. Several stacks can come from one',
    add: (context) => openPage<void>(context, SourceForm(system: system)),
    row: (context, j) => LinkRow(
      Ic.gitBranch,
      j.str('name'),
      () => openPage<void>(context, _SourceScreen(system: system, row: j)),
      subtitle: dots([_gitState(j.str('status')).$1, redactText(j.str('url'))]),
      tone: _gitState(j.str('status')).$2 == Tone.danger ? Tone.danger : null,
    ),
  );
}

class SourceForm extends ConsumerWidget {
  const SourceForm({super.key, required this.system, this.source});

  final String system;
  final J? source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = source, id = s?.str('id') ?? '';
    final link = s?.obj('connection') ?? const J({});
    return FieldsFormScreen(
      system: system,
      title: s == null ? 'Add a source' : 'Edit ${s.str('name')}',
      submit: s == null ? 'Add' : 'Save',
      fields: [
        const FieldSpec('name', label: 'Name'),
        const FieldSpec('url', label: 'Address', hint: 'https://github.com/team/app', optional: false),
        const FieldSpec('username', label: 'User name', help: 'Only for a private one'),
        FieldSpec(
          'password',
          label: 'Access token',
          secret: true,
          help: s == null ? '' : 'The old one stays when empty',
        ),
        const FieldSpec('tlsSkipVerify', label: 'Skip the certificate check', kind: FieldKind.boolean),
        const FieldSpec(
          'interval',
          label: 'Look for changes every',
          hint: '5m',
          help: 'Every stack from this source redeploys when its files changed. Never when empty',
        ),
        if (s == null) ...const [
          FieldSpec('public', label: 'Everyone may use it', kind: FieldKind.boolean),
          FieldSpec('users', label: 'People who may use it', kind: FieldKind.list, format: 'user'),
          FieldSpec('teams', label: 'Teams that may use it', kind: FieldKind.list, format: 'team'),
        ],
      ],
      preset: s == null
          ? const {}
          : {
              'name': s.str('name'),
              'url': s.str('url'),
              'username': link.obj('authentication').str('username'),
              'tlsSkipVerify': link.boolean('tlsSkipVerify'),
              'interval': s.str('interval'),
            },
      onSubmit: (context, v) async {
        String t(String k) => '${v[k] ?? ''}'.trim();
        List<int> ids(String k) => [
          for (final e in v[k] is List ? v[k]! as List : const <Object?>[]) int.tryParse('$e') ?? 0,
        ];
        final body = <String, Object?>{
          'name': t('name'),
          'url': t('url'),
          'tlsSkipVerify': v['tlsSkipVerify'] == true,
          'interval': t('interval'),
          if (t('username').isNotEmpty || t('password').isNotEmpty)
            'authentication': {
              'username': t('username'),
              if (t('password').isNotEmpty || s == null) 'password': t('password'),
            }
          else if (s != null && link.obj('authentication').raw.isNotEmpty)
            'authentication': const <String, Object?>{},
          if (s == null) ...{
            'public': v['public'] == true,
            'administratorsOnly': v['public'] != true && ids('users').isEmpty && ids('teams').isEmpty,
            'userAccesses': ids('users'),
            'teamAccesses': ids('teams'),
          },
        };
        try {
          final client = await ref.read(systemClientProvider(system).future);
          final got = J.of(
            await client.post(s == null ? '/gitops/sources/test' : '/gitops/sources/$id/test', body: body),
          );
          if (!context.mounted) return false;
          if (!got.boolean('success', true)) {
            showMessage(context, 'The repository can’t be read: ${got.str('error')}');
            return false;
          }
        } on SystemException catch (e) {
          if (context.mounted) showMessage(context, e.message);
          return false;
        }
        if (!context.mounted) return false;
        return runCall(
          context,
          system: system,
          verb: s == null ? 'POST' : 'PUT',
          path: s == null ? '/gitops/sources/git' : '/gitops/sources/$id',
          values: body,
          label: 'Save the source',
          confirm: s == null ? null : 'The change applies to every stack that comes from this source',
          confirmLabel: 'Save',
          done: 'Saved',
        );
      },
    );
  }
}

class _SourceScreen extends ConsumerWidget {
  const _SourceScreen({required this.system, required this.row});

  final String system;
  final J row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/gitops/sources/${row.str('id')}';
    final value = watchGet(ref, system, path);
    final s = J({...row.raw, ...J.of(value.value).raw});
    final uses = jList(watchGet(ref, system, '$path/workflows').value);
    final admin = watchAccess(ref, system).may('admin');
    final (words, tone) = _gitState(s.str('status'));
    return Scaffold(
      appBar: AppBar(
        title: Text(s.str('name'), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Ic.pencil, size: 20),
            onPressed: value.hasValue ? () => openPage<void>(context, SourceForm(system: system, source: s)) : null,
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await runCall(
                context,
                system: system,
                verb: 'DELETE',
                path: path,
                label: 'Remove ${s.str('name')}',
                confirm: 'Portainer forgets the repository and its login. It refuses while a stack comes from it',
                confirmLabel: 'Remove',
                destructive: true,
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
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, _) => ListView(
          padding: pagePadding,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: StatusLabel('', text: words, tone: tone),
            ),
            if (s.str('error').isNotEmpty)
              InlineNotice(
                s.str('error'),
                tone: NoticeTone.danger,
                margin: const EdgeInsets.symmetric(vertical: Space.x3),
              ),
            const SizedBox(height: Space.x3),
            FactsPanel(
              [
                ('Address', redactText(s.str('url'))),
                ('Login', s.obj('connection').obj('authentication').str('username')),
                ('Looks every', s.str('interval')),
                ('Last look', when(s, 'lastSync')),
              ],
              mono: const {'Address'},
            ),
            const SizedBox(height: Space.x4),
            if (admin)
              LinkPanel([
                LinkRow(Ic.lock, 'Who may use it', () {
                  final a = s.obj('access');
                  openPage<void>(
                    context,
                    FieldsFormScreen(
                      system: system,
                      title: 'Who may use ${s.str('name')}',
                      submit: 'Save',
                      fields: const [
                        FieldSpec('public', label: 'Everyone', kind: FieldKind.boolean),
                        FieldSpec('users', label: 'People', kind: FieldKind.list, format: 'user'),
                        FieldSpec('teams', label: 'Teams', kind: FieldKind.list, format: 'team'),
                      ],
                      preset: {'public': a.boolean('public'), 'users': a.strs('users'), 'teams': a.strs('teams')},
                      onSubmit: (context, v) => runCall(
                        context,
                        system: system,
                        verb: 'PUT',
                        path: '$path/access',
                        values: {
                          'public': v['public'] == true,
                          for (final k in ['users', 'teams'])
                            k: [
                              for (final e in v[k] is List ? v[k]! as List : const <Object?>[]) int.tryParse('$e') ?? 0,
                            ],
                        },
                        label: 'Change who may use it',
                        done: 'Saved',
                      ),
                    ),
                  );
                }),
              ]),
            PageHeader('Used by (${uses.length})'),
            if (uses.isEmpty) const NothingHere('Nothing yet'),
            if (uses.isNotEmpty) LinkPanel([for (final w in uses) _workflow(context, system, w)]),
          ],
        ),
      ),
    );
  }
}

LinkRow _workflow(BuildContext context, String system, J w) {
  final s = w.obj('status');
  final state = s.str('overall', s.str('status', w.str('status')));
  final (words, tone) = _gitState(state);
  return LinkRow(
    Ic.workflow,
    w.str('name'),
    () => openPage<void>(
      context,
      JsonScreen(system: system, title: w.str('name'), path: '/gitops/workflows/${w.str('id')}'),
    ),
    subtitle: dots([words, w.str('type'), when(w, 'lastSyncDate')]),
    tone: tone == Tone.danger ? Tone.danger : null,
  );
}

/// What is deployed from git.
class WorkflowsScreen extends StatelessWidget {
  const WorkflowsScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => PlainList(
    system: system,
    title: 'Workflows',
    path: '/gitops/workflows',
    empty: 'Nothing is deployed from git',
    row: (context, j) => _workflow(context, system, j),
  );
}

// The account ---------------------------------------------------------------

/// Changes one's own password.
class PasswordScreen extends ConsumerWidget {
  const PasswordScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = watchGet(ref, system, '/users/me');
    final id = _id(J.of(me.value));
    return FieldsFormScreen(
      system: system,
      title: 'Your password',
      submit: 'Change',
      fields: const [
        FieldSpec('Password', label: 'Present password', secret: true, optional: false),
        FieldSpec('NewPassword', label: 'New password', secret: true, optional: false),
        FieldSpec('again', label: 'New password again', secret: true, optional: false),
      ],
      plan: const FormPlan(
        note:
            'You are signed out everywhere. This app goes on when it uses an access token. Otherwise sign in again '
            'under this connection’s settings. Accounts from LDAP or OAuth change their password there',
      ),
      onSubmit: (context, v) {
        if (v['NewPassword'] != v['again']) {
          showMessage(context, 'The new passwords aren’t the same');
          return Future.value(false);
        }
        if (id == 0) return Future.value(false);
        return runCall(
          context,
          system: system,
          verb: 'PUT',
          path: '/users/$id/passwd',
          values: {'Password': v['Password'], 'NewPassword': v['NewPassword']},
          label: 'Change your password',
          done: 'The new password works now',
        );
      },
    );
  }
}

/// Tokens that sign in as this account.
class TokensScreen extends ConsumerWidget {
  const TokensScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = watchGet(ref, system, '/users/me');
    final id = _id(J.of(me.value));
    if (id == 0) {
      return Scaffold(
        appBar: AppBar(title: const Text('Access tokens')),
        body: SystemBody(
          system: system,
          value: me,
          onRetry: () => refreshGet(ref, system, '/users/me'),
          builder: (_, _) => const NothingHere('No account'),
        ),
      );
    }
    return PlainList(
      system: system,
      title: 'Access tokens',
      path: '/users/$id/tokens',
      addLabel: 'New token',
      about: 'A token may do everything your account may do, and works until you remove it',
      add: (context) => openPage<void>(
        context,
        FieldsFormScreen(
          system: system,
          title: 'New access token',
          submit: 'Make',
          fields: const [
            FieldSpec('description', label: 'What it is for', optional: false),
            FieldSpec('password', label: 'Your password', secret: true, help: 'Not for LDAP or OAuth accounts'),
          ],
          plan: const FormPlan(note: 'Portainer shows it only once. Nobody can read it later'),
          onSubmit: (context, v) async {
            // Portainer makes tokens only for a person who signed in.
            try {
              final secret = await withSession<String>(
                context,
                system,
                why: 'Portainer makes access tokens only for a person who signed in, not for another token',
                run: (client) async => J
                    .of(
                      await client.post(
                        '/users/$id/tokens',
                        body: {'description': v['description'], 'password': v['password'] ?? ''},
                      ),
                    )
                    .str('rawAPIKey'),
              );
              if (secret == null || !context.mounted) return false;
              ProviderScope.containerOf(context, listen: false).invalidate(systemQueryProvider);
              await showSecret('Shown only once', secret);
              return true;
            } on SystemException catch (e) {
              if (context.mounted) showMessage(context, e.message);
              return false;
            }
          },
        ),
      ),
      row: (context, j) => LinkRow(
        Ic.ticket,
        j.str('description'),
        () => runCall(
          context,
          system: system,
          verb: 'DELETE',
          path: '/users/$id/tokens/${j.integer('id')}',
          label: 'Remove ${j.str('description')}',
          confirm:
              'Whatever uses this token is locked out at once. If it is the one of this app, you have to sign in '
              'again here',
          confirmLabel: 'Remove',
          destructive: true,
          done: 'The token doesn’t work any more',
        ),
        subtitle: dots([
          '${j.str('prefix')}…',
          'made ${when(j, 'dateCreated')}',
          if (j.integer('lastUsed') > 0) 'used ${when(j, 'lastUsed')}',
        ]),
      ),
    );
  }
}

/// Helm repositories of this account.
class HelmRepositories extends ConsumerWidget {
  const HelmRepositories({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = _id(J.of(watchGet(ref, system, '/users/me').value));
    final path = '/users/${id == 0 ? 1 : id}/helm/repositories';
    final all = J.of(watchGet(ref, system, path).value).str('GlobalRepository');
    return PlainList(
      system: system,
      title: 'Helm repositories',
      path: path,
      addLabel: 'Add repository',
      about: all.isEmpty ? null : 'Everyone uses $all',
      listOf: (a) => J.of(a).objs('UserRepositories'),
      add: (context) => openPage<void>(
        context,
        FieldsFormScreen(
          system: system,
          title: 'Add a Helm repository',
          fields: const [FieldSpec('url', label: 'Address', hint: 'https://charts.example.com', optional: false)],
          onSubmit: (context, v) => runCall(
            context,
            system: system,
            verb: 'POST',
            path: path,
            values: v,
            label: 'Add the repository',
            done: 'Added',
          ),
        ),
      ),
      row: (context, j) => LinkRow(
        Ic.package,
        j.str('URL'),
        () => runCall(
          context,
          system: system,
          verb: 'DELETE',
          path: '$path/${_id(j)}',
          label: 'Remove the repository',
          confirm: 'What was installed from ${j.str('URL')} stays',
          confirmLabel: 'Remove',
          destructive: true,
          done: 'Removed',
        ),
      ),
    );
  }
}

/// What Portainer tells its administrators.
class NewsScreen extends ConsumerWidget {
  const NewsScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/motd');
    return Scaffold(
      appBar: AppBar(title: const Text('News from Portainer')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/motd'),
        builder: (context, data) {
          final j = J.of(data);
          if (j.str('Message').isEmpty) return const NothingHere('No news');
          return ListView(
            padding: pagePadding,
            children: [
              Text(j.str('Title'), style: context.text.titleLarge),
              const SizedBox(height: Space.x3),
              Text(plainText(j.str('Message')), style: context.text.bodyMedium),
            ],
          );
        },
      ),
    );
  }
}

/// Puts many environments into a group and gives them tags.
class _Relations extends StatelessWidget {
  const _Relations({required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Group and tags of several',
    submit: 'Save',
    fields: const [
      FieldSpec('envs', label: 'Environments', kind: FieldKind.list, format: 'environment', optional: false),
      FieldSpec('group', label: 'Group', format: 'environment-group', help: 'They keep theirs when empty'),
      FieldSpec('tags', label: 'Tags', kind: FieldKind.list, format: 'tag'),
      FieldSpec(
        'replace',
        label: 'Take their other tags away',
        kind: FieldKind.boolean,
        help: 'Otherwise these come on top',
      ),
    ],
    onSubmit: (context, v) {
      final ids = [for (final e in v['envs']! as List) int.parse('$e')];
      final group = int.tryParse('${v['group'] ?? ''}');
      final tags = {for (final e in v['tags'] is List ? v['tags']! as List : const <Object?>[]) int.parse('$e')};
      return runSystemAction(
        context,
        SystemAction(
          system: system,
          id: 'relations',
          label: 'Change ${many(ids.length, 'environment')}',
          confirm:
              'Who may open them follows their group, and edge groups that go by tags can change what is deployed on '
              'them',
          confirmLabel: 'Change',
          done: 'Saved',
          run: (client) async {
            final all = {
              for (final j in jList(await client.get('/endpoints', query: const {'excludeSnapshots': true})))
                j.integer('Id'): j,
            };
            await client.put(
              '/endpoints/relations',
              body: {
                'Relations': {
                  for (final id in ids)
                    '$id': {
                      'Group': ?group,
                      'Tags': {
                        if (v['replace'] != true)
                          for (final t in all[id]?.strs('TagIds') ?? const <String>[]) int.parse(t),
                        ...tags,
                      }.toList(),
                    },
                },
              },
            );
            return null;
          },
        ),
      );
    },
  );
}
