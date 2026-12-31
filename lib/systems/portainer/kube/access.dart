import 'package:flutter/material.dart';

import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

const _lost = 'Programs and people that need them may be locked out of the cluster';

/// What programs in the cluster sign in as, and what they may do.
class AccessLists extends StatelessWidget {
  const AccessLists({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => _Tabs('Access in the cluster', system, env, [
    ('Accounts', _list('/service_accounts', 'service accounts', Kind.serviceAccount)),
    ('Roles', _list('/roles', 'roles', Kind.role)),
    ('Who has them', _list('/role_bindings', 'role bindings', Kind.roleBinding)),
    ('Cluster roles', _list('/cluster_roles', 'cluster roles', Kind.clusterRole)),
    ('Who has these', _list('/cluster_role_bindings', 'cluster role bindings', Kind.clusterRoleBinding)),
  ]);

  Widget _list(String path, String what, Kind kind) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo(path),
    what: what,
    nameKey: 'name',
    namespaceKey: kind.namespaced ? 'namespace' : '',
    kind: kind,
    lost: _lost,
    isSystem: (j) => j.boolean('isSystem'),
    // The cluster and Portainer itself stand on these.
    locked: (j) => j.boolean('isSystem') || j.str('name').startsWith('portainer-'),
    row: (context, j) => LinkRow(
      kind.icon,
      j.str('name'),
      () => openPage<void>(
        context,
        ObjectScreen(
          system: system,
          env: env,
          kind: kind,
          namespace: j.str('namespace'),
          name: j.str('name'),
          lost: _lost,
          removable: !j.boolean('isSystem') && !j.str('name').startsWith('portainer-'),
          about: _about,
          steps: kind.name == 'ServiceAccount' ? (context, o) => [_pullSecrets(context, o)] : null,
        ),
      ),
      subtitle: dots([
        if (j.obj('roleRef').raw.isNotEmpty) 'gives ${j.obj('roleRef').str('name')}',
        if (j.objs('subjects').isNotEmpty) 'to ${j.objs('subjects').map((s) => s.str('name')).take(3).join(', ')}',
        if (j.objs('subjects').isEmpty) age(j.str('creationDate')),
      ]),
    ),
  );

  LinkRow _pullSecrets(BuildContext context, J o) {
    final meta = o.obj('metadata'), ns = meta.str('namespace');
    final now = o.objs('imagePullSecrets').map((s) => s.str('name')).toList();
    return LinkRow(
      Ic.keyRound,
      'Registry logins',
      () => openPage<void>(
        context,
        FieldsFormScreen(
          system: system,
          title: 'Registry logins of ${meta.str('name')}',
          submit: 'Save',
          place: {...env.place, 'namespace': ns},
          fields: const [
            FieldSpec('secrets', label: 'Secrets with a login', kind: FieldKind.list, format: 'kube-secret'),
          ],
          preset: {'secrets': now},
          onSubmit: (context, v) => runCall(
            context,
            system: system,
            verb: 'PUT',
            path: env.kubeInfo('/namespaces/$ns/service_accounts/${meta.str('name')}/image_pull_secrets'),
            values: {'secretNames': v['secrets'] ?? const <String>[]},
            label: 'Change the logins',
            done: 'Saved. New pods use them',
          ),
        ),
      ),
      subtitle: now.isEmpty ? 'None' : now.join(', '),
    );
  }

  static List<Widget> _about(BuildContext context, J o) {
    final rules = o.objs('rules'), subjects = o.objs('subjects'), role = o.obj('roleRef');
    return [
      if (role.raw.isNotEmpty) ...[
        const PageHeader('Gives'),
        FactsPanel([(role.str('kind') == 'ClusterRole' ? 'Cluster role' : 'Role', role.str('name'))]),
      ],
      if (subjects.isNotEmpty) ...[
        const PageHeader('To'),
        FactsPanel([
          for (final s in subjects)
            (
              switch (s.str('kind')) {
                'ServiceAccount' => 'Service account',
                final k => k,
              },
              dots([s.str('name'), s.str('namespace')]),
            ),
        ]),
      ],
      if (rules.isNotEmpty) ...[
        const PageHeader('Allows'),
        FactsPanel([
          for (final r in rules)
            (
              [...r.strs('resources'), ...r.strs('nonResourceURLs')].map((x) => x == '*' ? 'everything' : x).join(', '),
              dots([
                r.strs('verbs').contains('*') ? 'all of it' : r.strs('verbs').join(', '),
                if (r.strs('resourceNames').isNotEmpty) 'only ${r.strs('resourceNames').join(', ')}',
              ]),
            ),
        ]),
      ],
      if (o.str('kind') == 'ServiceAccount') ...[
        const PageHeader('Token'),
        FactsPanel([('Given to its pods', o.boolean('automountServiceAccountToken', true) ? 'Yes' : 'No')]),
      ],
    ];
  }
}

/// Lists beside each other under one title.
class _Tabs extends StatelessWidget {
  const _Tabs(this.title, this.system, this.env, this.tabs);

  final String title;
  final String system;
  final Env env;
  final List<(String, Widget)> tabs;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: tabs.length,
    child: Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [NamespaceButton(system: system, env: env)],
        bottom: TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [for (final (t, _) in tabs) Tab(text: t)],
        ),
      ),
      body: TabBarView(children: [for (final (_, w) in tabs) w]),
    ),
  );
}
