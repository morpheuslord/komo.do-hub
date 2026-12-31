import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/feedback.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'portainer_client.dart';

/// Who may use a thing, in Portainer's words.
String ownershipWords(J control) {
  if (control.raw.isEmpty || control.boolean('AdministratorsOnly')) return 'Administrators';
  if (control.boolean('Public')) return 'Everyone';
  final users = control.objs('UserAccesses').length, teams = control.objs('TeamAccesses').length;
  if (users + teams == 0) return 'Administrators';
  return users == 1 && teams == 0 ? 'One person' : 'Chosen people';
}

/// The row that shows and changes who may use something. [control] is what
/// the thing carries, or empty for something only administrators see.
LinkRow ownershipRow(
  BuildContext context, {
  required String system,
  required J control,
  required String resource,
  required int type,
  required String name,
  String? inherited,
}) => LinkRow(
  Ic.lock,
  'Who may use it',
  inherited != null
      ? () => showMessage(context, 'Set by $inherited: change it there')
      : () => openPage<void>(
          context,
          OwnershipScreen(system: system, control: control, resource: resource, type: type, name: name),
        ),
  trailing: ownershipWords(control),
);

/// What a call carries along for who may use the thing it makes.
/// [callPortainer] takes it out and sets it afterwards.
const accessKey = '@access';

const accessGroup = FormGroup('Who may use it', ['_everyone', '_users', '_teams'], open: false);

/// Asks for who may use something that is made. Left empty, it belongs to
/// administrators, or to the ordinary account that makes it.
List<FieldSpec> accessFields(BuildContext context, String system) {
  final admin = ProviderScope.containerOf(context, listen: false).read(apiRightsProvider(system)).value?.may('admin');
  return [
    if (admin ?? false) ...const [
      FieldSpec(
        '_everyone',
        label: 'Everyone who can open the environment',
        kind: FieldKind.boolean,
        help: 'Only administrators when nothing is set here',
      ),
      FieldSpec('_users', label: 'People', kind: FieldKind.list, format: 'user'),
    ],
    FieldSpec(
      '_teams',
      label: admin ?? false ? 'Teams' : 'Your teams',
      kind: FieldKind.list,
      format: 'team',
      help: admin ?? false ? '' : 'Only you when none is picked',
    ),
  ];
}

/// What was filled in there, or nothing.
Map<String, Object?>? accessOf(Map<String, Object?> v) {
  List<int> ids(String k) => v[k] is List ? [for (final e in v[k]! as List) ?int.tryParse('$e')] : const [];
  final everyone = v['_everyone'] == true, users = ids('_users'), teams = ids('_teams');
  if (!everyone && users.isEmpty && teams.isEmpty) return null;
  return {
    'AdministratorsOnly': false,
    'Public': everyone,
    'Users': everyone ? const <int>[] : users,
    'Teams': everyone ? const <int>[] : teams,
  };
}

/// The same questions on a screen that isn't a form of fields.
class AccessPanel extends StatelessWidget {
  const AccessPanel({super.key, required this.system, required this.value, required this.onChanged});

  final String system;
  final Map<String, Object?> value;
  final ValueChanged<Map<String, Object?>> onChanged;

  @override
  Widget build(BuildContext context) {
    final set = accessOf(value);
    return LinkPanel([
      LinkRow(
        Ic.lock,
        'Who may use it',
        () => openPage<void>(
          context,
          FieldsFormScreen(
            system: system,
            title: 'Who may use it',
            submit: 'Done',
            fields: accessFields(context, system),
            preset: value,
            onSubmit: (_, v) {
              onChanged(v);
              return Future.value(true);
            },
          ),
        ),
        trailing: set == null
            ? 'Nobody else'
            : set['Public'] == true
            ? 'Everyone'
            : 'Chosen people',
      ),
    ]);
  }
}

/// Sets who may use what [answer] says was just made.
Future<void> applyAccess(PortainerClient client, Object? answer, Map<String, Object?> access) async {
  final j = J.of(answer);
  final own = j.obj('ResourceControl'), inner = j.obj('Portainer').obj('ResourceControl');
  final id = (own.raw.isEmpty ? inner : own).integer('Id');
  try {
    if (id == 0) throw const ClientException('Portainer didn’t say what to set it on');
    final users = access['Users']! as List<int>;
    await client.put(
      '/resource_controls/$id',
      body: {
        ...access,
        // An ordinary account stays on its own thing.
        if (access['Public'] != true)
          'Users': {
            ...users,
            for (final u in (own.raw.isEmpty ? inner : own).objs('UserAccesses')) u.integer('UserId'),
          }.toList(),
      },
    );
  } on SystemException catch (e) {
    throw ClientException('It is there, but who may use it couldn’t be set: ${e.message}');
  }
}

/// Who may use a container, stack, volume and so on beside administrators.
class OwnershipScreen extends StatelessWidget {
  const OwnershipScreen({
    super.key,
    required this.system,
    required this.control,
    required this.resource,
    required this.type,
    required this.name,
  });

  final String system;
  final J control;

  /// What Portainer calls the thing: its ID, or `<environment>_<name>` for a
  /// stack.
  final String resource;

  /// 1 container, 2 service, 3 volume, 4 network, 5 secret, 6 stack,
  /// 7 config, 8 custom template, 9 Azure container group.
  final int type;
  final String name;

  @override
  Widget build(BuildContext context) {
    final id = control.integer('Id');
    return FieldsFormScreen(
      system: system,
      title: 'Who may use $name',
      submit: 'Save',
      typeKey: 'who',
      fields: const [
        FieldSpec(
          'who',
          label: 'Who',
          kind: FieldKind.choice,
          optional: false,
          options: ['admins', 'chosen', 'everyone'],
          optionLabels: {
            'admins': 'Only administrators',
            'chosen': 'Chosen people and teams',
            'everyone': 'Everyone who can open the environment',
          },
        ),
        FieldSpec('users', label: 'People', kind: FieldKind.list, format: 'user', types: ['chosen']),
        FieldSpec('teams', label: 'Teams', kind: FieldKind.list, format: 'team', types: ['chosen']),
      ],
      plan: const FormPlan(note: 'Administrators can always use it. Whoever may use it may also change and delete it'),
      preset: {
        'who': control.raw.isEmpty || control.boolean('AdministratorsOnly')
            ? 'admins'
            : control.boolean('Public')
            ? 'everyone'
            : 'chosen',
        'users': [for (final u in control.objs('UserAccesses')) '${u.integer('UserId')}'],
        'teams': [for (final t in control.objs('TeamAccesses')) '${t.integer('TeamId')}'],
      },
      onSubmit: (context, v) {
        List<int> ids(String k) =>
            v['who'] == 'chosen' && v[k] is List ? [for (final e in v[k]! as List) int.tryParse('$e') ?? 0] : const [];
        final users = ids('users'), teams = ids('teams');
        if (v['who'] == 'chosen' && users.isEmpty && teams.isEmpty) {
          showMessage(context, 'Pick at least one person or team');
          return Future.value(false);
        }
        return runCall(
          context,
          system: system,
          verb: id == 0 ? 'POST' : 'PUT',
          path: id == 0 ? '/resource_controls' : '/resource_controls/$id',
          values: {
            if (id == 0) ...{'ResourceID': resource, 'Type': '$type'},
            'AdministratorsOnly': v['who'] == 'admins',
            'Public': v['who'] == 'everyone',
            'Users': users,
            'Teams': teams,
          },
          label: 'Change who may use $name',
          done: 'Saved',
        );
      },
    );
  }
}
