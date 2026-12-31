import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../../ui/drawings/drawing.dart';
import '../../../ui/drawings/stores.dart';
import '../../../ui/icons.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/status.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'app_form.dart' show kubeName;
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

const _modes = {
  'ReadWriteOnce': 'One node reads and writes',
  'ReadWriteMany': 'Many nodes read and write',
  'ReadOnlyMany': 'Many nodes read',
  'ReadWriteOncePod': 'One pod reads and writes',
};

(String, Tone) _phase(String s) => switch (s) {
  'Bound' => ('In use', Tone.success),
  'Available' => ('Free', Tone.success),
  'Pending' => ('Waiting for a volume', Tone.busy),
  'Released' => ('Its claim is gone', Tone.warning),
  'Lost' => ('Its volume is gone', Tone.danger),
  'Failed' => ('Failed', Tone.danger),
  _ => (s, Tone.idle),
};

/// The space apps asked for.
class ClaimsList extends ConsumerWidget {
  const ClaimsList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo('/persistent_volume_claims');
    final scope = ref.watch(kubeScopeProvider((system, env.id)));
    final own = systemNamespaces(watchNamespaces(ref, system, env));
    final all = [
      for (final j in jList(watchGet(ref, system, path).value))
        if (scope.shows(j.str('namespace'), own)) j,
    ];
    return KubeRows(
      system: system,
      env: env,
      path: path,
      what: 'volume claims',
      nameKey: 'name',
      namespaceKey: 'namespace',
      kind: Kind.claim,
      lost: 'What is saved in them is usually deleted too, for good',
      addLabel: 'New claim',
      add: (context) => openPage<void>(context, _NewClaim(system: system, env: env)),
      top: [
        if (all.isNotEmpty)
          Center(
            child: DrawingView(
              StoresDrawing([
                for (final j in all)
                  StoreFigure(
                    name: j.str('name'),
                    ok: j.str('phase') != 'Lost',
                    shared: j.strs('humanReadableAccessModes').any((m) => m.endsWith('Many')),
                  ),
              ]),
              maxHeight: 170,
            ),
          ),
      ],
      row: (context, j) {
        final apps = j.objs('owningApplications').map((a) => a.str('Name')).toSet();
        final (words, tone) = _phase(j.str('phase'));
        return LinkRow(
          Ic.hardDrive,
          j.str('name'),
          () => openPage<void>(context, ClaimScreen(system: system, env: env, claim: j)),
          subtitle: dots([
            words,
            if (apps.isEmpty) 'no app uses it' else 'for ${apps.join(', ')}',
            j.str('storageClass'),
          ]),
          trailing: j.str('storageRequest'),
          tone: tone == Tone.danger ? tone : null,
        );
      },
    );
  }
}

class ClaimScreen extends StatelessWidget {
  const ClaimScreen({super.key, required this.system, required this.env, required this.claim});

  final String system;
  final Env env;
  final J claim;

  @override
  Widget build(BuildContext context) {
    final ns = claim.str('namespace'), name = claim.str('name');
    return ObjectScreen(
      system: system,
      env: env,
      kind: Kind.claim,
      namespace: ns,
      name: name,
      lost: 'What is saved in it is usually deleted too, for good. To keep it, first set its volume to stay',
      about: (context, o) {
        final spec = o.obj('spec'), status = o.obj('status');
        return [
          const PageHeader('Space'),
          FactsPanel([
            ('State', _phase(status.str('phase')).$1),
            ('Asked for', spec.obj('resources').obj('requests').str('storage')),
            ('Has', status.obj('capacity').str('storage')),
            ('Who may use it', spec.strs('accessModes').map((m) => _modes[m] ?? m).join(', ')),
            ('Storage class', spec.str('storageClassName')),
            ('Used by', claim.objs('owningApplications').map((a) => a.str('Name')).toSet().join(', ')),
          ]),
        ];
      },
      steps: (context, o) => [
        if (o.obj('spec').str('volumeName').isNotEmpty)
          LinkRow(
            Ic.hardDrive,
            'Its volume',
            () =>
                openPage<void>(context, VolumeScreen(system: system, env: env, name: o.obj('spec').str('volumeName'))),
            trailing: o.obj('spec').str('volumeName'),
          ),
        LinkRow(
          Ic.expand,
          'Make it larger',
          claim.boolean('allowVolumeExpansion') ? () => _grow(context, ns, name, o) : null,
          subtitle: claim.boolean('allowVolumeExpansion')
              ? 'It can’t be made smaller again'
              : 'Its storage class doesn’t allow it',
        ),
      ],
    );
  }

  Future<void> _grow(BuildContext context, String ns, String name, J o) async {
    final now = o.obj('spec').obj('resources').obj('requests').str('storage');
    final to = await askText(context, title: 'New size', initial: now, hint: '10Gi', action: 'Grow');
    if (to == null || to.isEmpty || to == now || !context.mounted) return;
    if (quantity(to) <= quantity(now)) return showMessage(context, 'It has $now already and only grows');
    await runCall(
      context,
      system: system,
      verb: 'PUT',
      path: env.kubeInfo('/persistent_volume_claims/resize'),
      values: {'namespace': ns, 'name': name, 'newSize': to},
      label: 'Grow $name to $to',
      done: '$name grows. Some storage shows it only after its app starts again',
    );
  }
}

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();

class _NewClaim extends ConsumerWidget {
  const _NewClaim({required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ns = ref.read(kubeScopeProvider((system, env.id))).namespace;
    return FieldsFormScreen(
      system: system,
      title: 'New volume claim',
      submit: 'Create',
      place: env.place,
      preset: {'namespace': ns.isEmpty ? 'default' : ns, 'mode': 'ReadWriteOnce'},
      fields: [
        const FieldSpec('name', label: 'Name', optional: false),
        const FieldSpec('namespace', label: 'Namespace', format: 'kube-namespace', optional: false),
        const FieldSpec('size', label: 'Size', hint: '5Gi', optional: false),
        const FieldSpec(
          'class',
          label: 'Storage class',
          format: 'kube-storage-class',
          help: 'The usual one when empty',
        ),
        FieldSpec(
          'mode',
          label: 'Who may use it',
          kind: FieldKind.choice,
          options: _modes.keys.toList(),
          optionLabels: _modes,
          optional: false,
        ),
      ],
      onSubmit: (context, v) {
        if (!kubeName.hasMatch(_t(v, 'name'))) {
          throw const ClientException('A name starts with a small letter and has only small letters, digits and -');
        }
        if (quantity(_t(v, 'size')) <= 0) throw const ClientException('Write the size like 5Gi');
        return kubeAction(
          context,
          system: system,
          env: env,
          id: 'claim:${_t(v, 'namespace')}/${_t(v, 'name')}',
          label: 'Create ${_t(v, 'name')}',
          done: '${_t(v, 'name')} is there. Some storage makes the volume only when an app uses it',
          run: (client) async {
            await client.post(
              env.kube(Kind.claim.list(_t(v, 'namespace'))),
              body: {
                'apiVersion': 'v1',
                'kind': 'PersistentVolumeClaim',
                'metadata': {'name': _t(v, 'name'), 'namespace': _t(v, 'namespace')},
                'spec': {
                  'accessModes': [_t(v, 'mode')],
                  if (_t(v, 'class').isNotEmpty) 'storageClassName': _t(v, 'class'),
                  'resources': {
                    'requests': {'storage': _t(v, 'size')},
                  },
                },
              },
            );
            return null;
          },
        );
      },
    );
  }
}

const _reclaim = {
  'Retain': 'Stays when its claim is removed',
  'Delete': 'Is deleted with its claim',
  'Recycle': 'Is emptied and used again',
};

/// The space itself.
class VolumesList extends StatelessWidget {
  const VolumesList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/persistent_volumes'),
    what: 'volumes',
    nameKey: 'name',
    namespaceKey: '',
    kind: Kind.volume,
    lost: 'The cluster forgets them. What is saved behind them can stay, but nothing leads to it',
    // One in use is removed with its claim.
    locked: (j) => j.str('status') == 'Bound',
    row: (context, j) {
      final (words, tone) = _phase(j.str('status'));
      final c = j.obj('claimRef');
      return LinkRow(
        Ic.hardDrive,
        j.str('name'),
        () => openPage<void>(context, VolumeScreen(system: system, env: env, name: j.str('name'))),
        subtitle: dots([
          words,
          if (c.raw.isNotEmpty) '${c.str('namespace')}/${c.str('name')}',
          _reclaim[j.str('persistentVolumeReclaimPolicy')],
        ]),
        trailing: j.obj('capacity').str('storage'),
        tone: tone == Tone.danger ? tone : null,
      );
    },
  );
}

class VolumeScreen extends StatelessWidget {
  const VolumeScreen({super.key, required this.system, required this.env, required this.name});

  final String system;
  final Env env;
  final String name;

  @override
  Widget build(BuildContext context) => ObjectScreen(
    system: system,
    env: env,
    kind: Kind.volume,
    namespace: '',
    name: name,
    lost: 'The cluster forgets it. What is saved behind it can stay, but nothing leads to it',
    about: (context, o) {
      final spec = o.obj('spec'), claim = spec.obj('claimRef');
      return [
        const PageHeader('Space'),
        FactsPanel([
          ('State', _phase(o.obj('status').str('phase')).$1),
          ('Size', spec.obj('capacity').str('storage')),
          ('Who may use it', spec.strs('accessModes').map((m) => _modes[m] ?? m).join(', ')),
          ('Afterwards', _reclaim[spec.str('persistentVolumeReclaimPolicy')] ?? ''),
          ('Claim', claim.raw.isEmpty ? '' : '${claim.str('namespace')}/${claim.str('name')}'),
          ('Storage class', spec.str('storageClassName')),
          for (final k in ['hostPath', 'local'])
            if (spec.has(k)) ('Folder on the node', spec.obj(k).str('path')),
          if (spec.has('nfs')) ('NFS', '${spec.obj('nfs').str('server')}:${spec.obj('nfs').str('path')}'),
          if (spec.has('csi')) ('Driver', spec.obj('csi').str('driver')),
        ]),
      ];
    },
    steps: (context, o) => [
      LinkRow(
        Ic.shieldCheck,
        'What happens with it afterwards',
        () => openPage<void>(
          context,
          FieldsFormScreen(
            system: system,
            title: name,
            submit: 'Save',
            fields: [
              FieldSpec(
                'policy',
                label: 'When its claim is removed, it',
                kind: FieldKind.choice,
                options: _reclaim.keys.toList(),
                optionLabels: _reclaim,
                optional: false,
              ),
            ],
            preset: {'policy': o.obj('spec').str('persistentVolumeReclaimPolicy')},
            onSubmit: (context, v) => runCall(
              context,
              system: system,
              verb: 'PUT',
              path: env.kubeInfo('/persistent_volumes/reclaim_policy'),
              values: {'name': name, 'reclaimPolicy': _t(v, 'policy')},
              label: 'Change $name',
              done: 'Saved',
            ),
          ),
        ),
        subtitle: _reclaim[o.obj('spec').str('persistentVolumeReclaimPolicy')],
      ),
    ],
  );
}

class ClassesList extends StatelessWidget {
  const ClassesList({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo('/storage_classes'),
    what: 'storage classes',
    nameKey: 'name',
    namespaceKey: '',
    kind: Kind.storageClass,
    lost: 'New claims of the class wait forever. Volumes that are there stay',
    row: (context, j) => LinkRow(
      Ic.database,
      j.str('name'),
      () => openPage<void>(
        context,
        ObjectScreen(
          system: system,
          env: env,
          kind: Kind.storageClass,
          namespace: '',
          name: j.str('name'),
          lost: 'New claims of the class wait forever. Volumes that are there stay',
          steps: (context, o) {
            final usual =
                o.obj('metadata').strMap('annotations')['storageclass.kubernetes.io/is-default-class'] == 'true';
            final grows = o.boolean('allowVolumeExpansion');
            return [
              LinkRow(
                Ic.star,
                usual ? 'This is the usual one' : 'Make it the usual one',
                usual
                    ? null
                    : () => runCall(
                        context,
                        system: system,
                        verb: 'PUT',
                        path: env.kubeInfo('/storage_classes/${Uri.encodeComponent(j.str('name'))}/default'),
                        label: 'Make ${j.str('name')} the usual one',
                        done: 'Claims that name no class get this one',
                      ),
                subtitle: 'For claims that name no class',
              ),
              LinkRow(
                Ic.expand,
                grows ? 'Its volumes can grow' : 'Its volumes can’t grow',
                () => kubeAction(
                  context,
                  system: system,
                  env: env,
                  id: 'class:${j.str('name')}',
                  label: grows ? 'Stop volumes from growing' : 'Let volumes grow',
                  confirm: grows ? null : 'The driver ${j.str('provisioner')} has to support it',
                  confirmLabel: 'Allow',
                  done: 'Saved',
                  run: (client) async {
                    await kubePatch(client, env.kube(Kind.storageClass.path('', j.str('name'))), {
                      'allowVolumeExpansion': !grows,
                    }, type: mergePatch);
                    return null;
                  },
                ),
              ),
            ];
          },
        ),
      ),
      subtitle: dots([
        if (j.boolean('isDefault')) 'the usual one',
        j.str('provisioner'),
        if (j.boolean('allowVolumeExpansion')) 'can grow',
      ]),
    ),
  );
}
