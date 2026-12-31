import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/format.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../forms/field_spec.dart';
import '../../forms/fields_form_screen.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../../ui/text_editor_screen.dart';
import '../../ui/transfer.dart';
import '../models.dart';
import 'app_form.dart' show ownerOf;
import 'kube.dart';
import 'lists.dart';
import 'object_screen.dart';

const secretTypes = {
  'Opaque': 'Anything',
  'kubernetes.io/dockerconfigjson': 'Login of a registry',
  'kubernetes.io/tls': 'Certificate with its key',
  'kubernetes.io/basic-auth': 'User name and password',
  'kubernetes.io/ssh-auth': 'SSH key',
  'kubernetes.io/service-account-token': 'Token of a service account',
  'kubernetes.io/dockercfg': 'Login of a registry, old kind',
  'bootstrap.kubernetes.io/token': 'Token to join the cluster',
};

/// Config maps or secrets.
class ConfigView extends StatelessWidget {
  const ConfigView({super.key, required this.system, required this.env, required this.secret});

  final String system;
  final Env env;
  final bool secret;

  @override
  Widget build(BuildContext context) => KubeRows(
    system: system,
    env: env,
    path: env.kubeInfo(secret ? '/secrets' : '/configmaps'),
    query: const {'isUsed': true},
    what: secret ? 'secrets' : 'config maps',
    kind: secret ? Kind.secret : Kind.configMap,
    lost: 'Their values are lost. Pods that use them keep running, but can’t start again without them',
    // Every namespace gets this one from the cluster.
    isSystem: (j) => j.str('Name') == 'kube-root-ca.crt',
    addLabel: secret ? 'New secret' : 'New config map',
    add: (context) => openPage<void>(context, NewConfigScreen(system: system, env: env, secret: secret)),
    row: (context, j) => LinkRow(
      secret ? Ic.keyRound : Ic.fileCog,
      j.str('Name'),
      () => openPage<void>(
        context,
        ConfigScreen(system: system, env: env, secret: secret, namespace: j.str('Namespace'), name: j.str('Name')),
      ),
      subtitle: dots([
        if (secret) secretTypes[j.str('SecretType')] ?? j.str('SecretType'),
        if (!j.boolean('IsUsed')) 'not used',
        age(j.str('CreationDate')),
      ]),
    ),
  );
}

/// The value of one entry: text, or bytes that aren't.
class ConfigEntry {
  const ConfigEntry(this.key, this.bytes, {this.binary = false});

  final String key;
  final Uint8List bytes;

  /// Kept among the binary entries of a config map.
  final bool binary;

  String? get text {
    if (binary) return null;
    try {
      final s = utf8.decode(bytes);
      return s.contains('\u0000') ? null : s;
    } on FormatException {
      return null;
    }
  }
}

/// The entries of a config map or a secret, whose values come encoded.
List<ConfigEntry> entriesOf(J object, {required bool secret}) {
  Uint8List decode(String s) {
    try {
      return base64Decode(s.replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      return Uint8List(0);
    }
  }

  return [
    for (final e in object.obj('data').raw.entries)
      ConfigEntry(e.key, secret ? decode('${e.value}') : Uint8List.fromList(utf8.encode('${e.value}'))),
    if (!secret)
      for (final e in object.obj('binaryData').raw.entries) ConfigEntry(e.key, decode('${e.value}'), binary: true),
  ]..sort((a, b) => a.key.compareTo(b.key));
}

/// One config map or secret with its entries.
class ConfigScreen extends ConsumerStatefulWidget {
  const ConfigScreen({
    super.key,
    required this.system,
    required this.env,
    required this.secret,
    required this.namespace,
    required this.name,
  });

  final String system;
  final Env env;
  final bool secret;
  final String namespace;
  final String name;

  @override
  ConsumerState<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends ConsumerState<ConfigScreen> {
  late bool _open = !widget.secret;

  Kind get kind => widget.secret ? Kind.secret : Kind.configMap;
  String get path => widget.env.kube(kind.path(widget.namespace, widget.name));

  Future<bool> _save(BuildContext context, ConfigEntry? old, String key, Uint8List? bytes, String label) => kubeAction(
    context,
    system: widget.system,
    env: widget.env,
    id: 'entry:${widget.namespace}/${widget.name}/$key',
    label: label,
    confirm: bytes == null ? 'Its value is lost, and pods that need it can’t start again' : null,
    confirmLabel: 'Remove',
    destructive: true,
    done: bytes == null ? '$key removed' : 'Saved. Apps take it when they start again',
    run: (client) async {
      String? text;
      if (bytes != null && !widget.secret) {
        final e = ConfigEntry(key, bytes, binary: old?.binary ?? false);
        text = e.text;
      }
      await kubePatch(
        client,
        path,
        widget.secret || text != null || (bytes == null && !(old?.binary ?? false))
            ? {
                'data': {key: bytes == null ? null : (widget.secret ? base64Encode(bytes) : text)},
              }
            : {
                'binaryData': {key: bytes == null ? null : base64Encode(bytes)},
              },
        type: mergePatch,
      );
      return null;
    },
  );

  Future<void> _edit(ConfigEntry e) async {
    final text = e.text;
    if (text == null) return showMessage(context, 'This isn’t text. Replace it with a file');
    await openPage<void>(
      context,
      TextEditorScreen(
        system: widget.system,
        title: e.key,
        action: 'Save',
        text: text,
        onSave: (context, t) => _save(context, e, e.key, utf8.encode(t), 'Save ${e.key}'),
      ),
    );
  }

  Future<void> _add({required bool file}) async {
    if (file) {
      final picked = await pickFile(context);
      if (picked == null || !mounted) return;
      if ((picked.size ?? 0) > 1 << 20) return showMessage(context, 'An entry can have 1 MB at most');
      final key = await askText(context, title: 'Name of the entry', initial: picked.name, action: 'Add');
      if (key == null || key.isEmpty) return;
      final out = BytesBuilder(copy: false);
      await for (final part in picked.read()) {
        out.add(part);
        if (out.length > 1 << 20) {
          if (mounted) showMessage(context, 'An entry can have 1 MB at most');
          return;
        }
      }
      if (mounted) await _save(context, null, key, out.takeBytes(), 'Add $key');
      return;
    }
    final key = await askText(context, title: 'Name of the entry', hint: 'COLOR', action: 'Next');
    if (key == null || key.isEmpty || !mounted) return;
    await openPage<void>(
      context,
      TextEditorScreen(
        system: widget.system,
        title: key,
        action: 'Add',
        onSave: (context, t) => _save(context, null, key, utf8.encode(t), 'Add $key'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env;
    final value = watchGet(ref, system, path);
    final infoPath = env.kubeInfo(
      '/namespaces/${widget.namespace}/${widget.secret ? 'secrets' : 'configmaps'}/${widget.name}',
    );
    final used = J.of(watchGet(ref, system, infoPath).value).objs('ConfigurationOwners');
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Ic.trash2, size: 20),
            onPressed: () async {
              final ok = await removeObject(
                context,
                system,
                env,
                kind,
                widget.namespace,
                widget.name,
                lost: 'Its values are lost. Pods that use it can’t start again without it',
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
        builder: (context, data) {
          final o = J.of(data), meta = o.obj('metadata');
          final entries = entriesOf(o, secret: widget.secret);
          final fixed = o.boolean('immutable');
          return ListView(
            padding: pagePadding,
            children: [
              FactsPanel([
                if (widget.secret) ('Kind', secretTypes[o.str('type')] ?? o.str('type')),
                ('Namespace', widget.namespace),
                ('Made', moment(meta.str('creationTimestamp'))),
                ('Used by', {for (final u in used) u.str('Name', u.str('name'))}.where((s) => s.isNotEmpty).join(', ')),
                if (fixed) ('Changes', 'It can’t be changed, only removed'),
              ]),
              PageHeader(
                'Entries (${entries.length})',
                trailing: !widget.secret
                    ? null
                    : TextButton.icon(
                        onPressed: () => setState(() => _open = !_open),
                        icon: Icon(_open ? Ic.eyeOff : Ic.eye, size: 16),
                        label: Text(_open ? 'Hide' : 'Show'),
                      ),
              ),
              if (entries.isEmpty) const NothingHere('No entries'),
              for (final e in entries) ...[_tile(e, fixed), const SizedBox(height: Space.x2)],
              if (!fixed)
                LinkPanel([
                  LinkRow(Ic.plus, 'Add an entry', () => _add(file: false)),
                  LinkRow(Ic.fileUp, 'Add a file', () => _add(file: true), subtitle: 'Of any kind, up to 1 MB'),
                ]),
              const SizedBox(height: Space.x4),
              LinkPanel(objectLinks(context, system, env, kind, widget.namespace, widget.name, uid: meta.str('uid'))),
              ...metaPanels(meta),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(ConfigEntry e, bool fixed) {
    final text = e.text;
    return Panel(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x1, Space.x3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(e.key, style: monoStyle(context, size: 12.5, color: context.palette.textSecondary)),
              ),
              IconButton(
                tooltip: 'Copy ${e.key}',
                icon: const Icon(Ic.copy, size: 18),
                onPressed: text == null
                    ? null
                    : () => copyToClipboard(
                        context,
                        text,
                        what: e.key,
                        secret: widget.secret,
                        clearAfter: widget.secret ? const Duration(minutes: 1) : null,
                      ),
              ),
              if (!fixed) ...[
                IconButton(tooltip: 'Edit ${e.key}', icon: const Icon(Ic.pencil, size: 18), onPressed: () => _edit(e)),
                IconButton(
                  tooltip: 'Remove ${e.key}',
                  icon: const Icon(Ic.trash2, size: 18),
                  onPressed: () => _save(context, e, e.key, null, 'Remove ${e.key}'),
                ),
              ],
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: Space.x3),
            child: Text(
              !_open
                  ? '••••••••'
                  : text == null
                  ? 'A file with ${Fmt.bytes(e.bytes.length)}'
                  : text.length > 2000
                  ? '${text.substring(0, 2000)}…'
                  : text,
              maxLines: 12,
              overflow: TextOverflow.ellipsis,
              semanticsLabel: _open ? null : 'Hidden',
              style: monoStyle(context, size: 12),
            ),
          ),
        ],
      ),
    );
  }
}

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();

/// Makes a config map or a secret.
class NewConfigScreen extends ConsumerWidget {
  const NewConfigScreen({super.key, required this.system, required this.env, required this.secret});

  final String system;
  final Env env;
  final bool secret;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ns = ref.read(kubeScopeProvider((system, env.id))).namespace;
    final kind = secret ? Kind.secret : Kind.configMap;
    return FieldsFormScreen(
      system: system,
      title: secret ? 'New secret' : 'New config map',
      submit: 'Create',
      typeKey: secret ? 'type' : null,
      place: env.place,
      preset: {'namespace': ns.isEmpty ? 'default' : ns, if (secret) 'type': 'Opaque'},
      fields: [
        const FieldSpec('name', label: 'Name', hint: 'settings', optional: false),
        const FieldSpec('namespace', label: 'Namespace', format: 'kube-namespace', optional: false),
        if (secret)
          FieldSpec(
            'type',
            label: 'Kind',
            kind: FieldKind.choice,
            optional: false,
            options: secretTypes.keys.toList(),
            optionLabels: secretTypes,
          ),
        const FieldSpec(
          'server',
          label: 'Registry',
          hint: 'ghcr.io',
          types: ['kubernetes.io/dockerconfigjson'],
          optional: false,
        ),
        const FieldSpec(
          'username',
          label: 'User name',
          types: ['kubernetes.io/dockerconfigjson', 'kubernetes.io/basic-auth'],
        ),
        const FieldSpec(
          'password',
          label: 'Password or token',
          secret: true,
          types: ['kubernetes.io/dockerconfigjson', 'kubernetes.io/basic-auth'],
        ),
        const FieldSpec(
          'tls.crt',
          label: 'Certificate, with its chain',
          multiline: true,
          types: ['kubernetes.io/tls'],
          optional: false,
        ),
        const FieldSpec(
          'tls.key',
          label: 'Its key',
          multiline: true,
          secret: true,
          types: ['kubernetes.io/tls'],
          optional: false,
        ),
        const FieldSpec(
          'ssh-privatekey',
          label: 'Private key',
          multiline: true,
          secret: true,
          types: ['kubernetes.io/ssh-auth'],
          optional: false,
        ),
        const FieldSpec(
          'account',
          label: 'Service account',
          types: ['kubernetes.io/service-account-token'],
          optional: false,
        ),
        FieldSpec(
          'entries',
          label: 'Entries',
          multiline: true,
          hint: 'KEY=value',
          secret: secret,
          types: secret ? const ['Opaque', 'kubernetes.io/dockercfg', 'bootstrap.kubernetes.io/token'] : const [],
          help: 'One in a line. Longer texts and files are added afterwards',
        ),
      ],
      onSubmit: (context, v) async {
        final name = _t(v, 'name'), to = _t(v, 'namespace');
        final type = _t(v, 'type');
        final data = configData(type, v);
        final ok = await kubeAction(
          context,
          system: system,
          env: env,
          id: 'create:${kind.name}:$to/$name',
          label: 'Create $name',
          done: '$name is there',
          run: (client) async {
            final me = J.of(await client.get('/users/me')).str('Username');
            await client.post(
              env.kube(kind.list(to)),
              body: {
                'apiVersion': 'v1',
                'kind': kind.name,
                'metadata': {
                  'name': name,
                  'namespace': to,
                  if (ownerOf(me).isNotEmpty) 'labels': {configOwnerLabel: ownerOf(me)},
                  if (_t(v, 'account').isNotEmpty)
                    'annotations': {'kubernetes.io/service-account.name': _t(v, 'account')},
                },
                if (secret) 'type': type,
                secret ? 'stringData' : 'data': data,
              },
            );
            return null;
          },
        );
        if (ok && context.mounted && data.isEmpty && type != 'kubernetes.io/service-account-token') {
          await openPage<void>(
            context,
            ConfigScreen(system: system, env: env, secret: secret, namespace: to, name: name),
          );
        }
        return ok;
      },
    );
  }
}

/// The entries of a new secret of [type], from the form.
Map<String, String> configData(String type, Map<String, Object?> v) => switch (type) {
  'kubernetes.io/dockerconfigjson' => {
    '.dockerconfigjson': jsonEncode({
      'auths': {
        _t(v, 'server'): {
          'username': _t(v, 'username'),
          'password': '${v['password'] ?? ''}',
          'auth': base64Encode(utf8.encode('${_t(v, 'username')}:${v['password'] ?? ''}')),
        },
      },
    }),
  },
  'kubernetes.io/basic-auth' => {
    if (_t(v, 'username').isNotEmpty) 'username': _t(v, 'username'),
    'password': '${v['password'] ?? ''}',
  },
  'kubernetes.io/tls' => {'tls.crt': '${_t(v, 'tls.crt')}\n', 'tls.key': '${_t(v, 'tls.key')}\n'},
  'kubernetes.io/ssh-auth' => {'ssh-privatekey': '${_t(v, 'ssh-privatekey')}\n'},
  _ => readPairs('${v['entries'] ?? ''}'),
};
