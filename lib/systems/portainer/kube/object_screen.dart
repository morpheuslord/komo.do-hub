import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/feedback.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../core/system_client.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../../ui/text_editor_screen.dart';
import '../models.dart';
import 'kube.dart';
import 'yaml.dart';

Future<void> openObject(BuildContext context, String system, Env env, Kind kind, String ns, String name) =>
    openPage<void>(context, ObjectScreen(system: system, env: env, kind: kind, namespace: ns, name: name));

/// Any one object of the cluster: what it is, how it is described, what
/// happened to it, and its YAML to read and change.
class ObjectScreen extends ConsumerWidget {
  const ObjectScreen({
    super.key,
    required this.system,
    required this.env,
    required this.kind,
    required this.namespace,
    required this.name,
    this.lost,
    this.about,
    this.steps,
    this.removable = true,
  });

  final String system;
  final Env env;
  final Kind kind;
  final String namespace;
  final String name;

  /// What is lost when it is removed.
  final String? lost;

  /// What this kind has to say, between the facts and the links.
  final List<Widget> Function(BuildContext context, J object)? about;
  final List<LinkRow> Function(BuildContext context, J object)? steps;
  final bool removable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kube(kind.path(namespace, name));
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          if (removable)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () async {
                final ok = await removeObject(context, system, env, kind, namespace, name, lost: lost);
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
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path),
            child: ListView(
              padding: pagePadding,
              children: [
                FactsPanel([
                  ('Kind', '${kind.one[0].toUpperCase()}${kind.one.substring(1)}'),
                  ('Namespace', namespace),
                  ('Made', moment(meta.str('creationTimestamp'))),
                ]),
                ...?about?.call(context, o),
                const SizedBox(height: Space.x4),
                LinkPanel([
                  ...?steps?.call(context, o),
                  ...objectLinks(context, system, env, kind, namespace, name, uid: meta.str('uid')),
                ]),
                ...metaPanels(meta),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Labels and notes of an object.
List<Widget> metaPanels(J meta) {
  final labels = meta.strMap('labels');
  final notes = {...meta.strMap('annotations')}
    ..removeWhere((k, v) => k == 'kubectl.kubernetes.io/last-applied-configuration');
  return [
    if (labels.isNotEmpty) ...[const PageHeader('Labels'), PairsPanel(labels, hide: false)],
    if (notes.isNotEmpty) ...[const PageHeader('Annotations'), PairsPanel(notes, hide: false)],
  ];
}

/// The pages that every object has.
List<LinkRow> objectLinks(
  BuildContext context,
  String system,
  Env env,
  Kind kind,
  String ns,
  String name, {
  String uid = '',
}) => [
  LinkRow(
    Ic.fileCode,
    'YAML',
    () => openYaml(context, system, env, kind, ns, name),
    subtitle: 'Read and change everything about it',
  ),
  LinkRow(
    Ic.scrollText,
    'Describe',
    () => openPage<void>(context, DescribeScreen(system: system, env: env, kind: kind, namespace: ns, name: name)),
    subtitle: 'What kubectl describe says',
  ),
  LinkRow(
    Ic.activity,
    'Events',
    () => openPage<void>(
      context,
      KubeEventsScreen(
        system: system,
        env: env,
        namespace: ns,
        title: 'Events of $name',
        about: {if (uid.isNotEmpty) uid, name},
      ),
    ),
  ),
];

Future<bool> removeObject(
  BuildContext context,
  String system,
  Env env,
  Kind kind,
  String ns,
  String name, {
  String? lost,
}) => kubeAction(
  context,
  system: system,
  env: env,
  id: 'remove:${kind.name}:$ns/$name',
  label: 'Remove $name',
  confirm: 'The ${kind.one} is deleted in ${env.name}${ns.isEmpty ? '' : ', namespace $ns'}. ${lost ?? ''}'.trim(),
  confirmLabel: 'Remove',
  destructive: true,
  typeToConfirm: lost == null ? null : name,
  done: '$name removed',
  run: (client) async {
    await client.delete(env.kube(kind.path(ns, name)));
    return null;
  },
);

/// Whether two readings of an object ask for the same, whatever its state.
bool sameWish(J a, J b) {
  Object? wish(J o) => {...tidy(o)}..remove('status');
  return jsonEncode(wish(a)) == jsonEncode(wish(b));
}

/// Opens an object as YAML. Its values are asked about before a secret
/// shows them.
Future<void> openYaml(BuildContext context, String system, Env env, Kind kind, String ns, String name) async {
  if (kind.name == 'Secret' &&
      !await confirmAction(
        context,
        title: 'Show the secret?',
        message: 'The YAML has the values of “$name”, only encoded, not encrypted',
        confirmLabel: 'Show',
      )) {
    return;
  }
  if (!context.mounted) return;
  final path = env.kube(kind.path(ns, name));
  J? opened;
  await openPage<void>(
    context,
    TextEditorScreen(
      system: system,
      title: name,
      action: 'Apply',
      load: (client) async => toYaml(tidy(opened = J.of(await client.get(path)), version: true)),
      onSave: (context, text) => kubeAction(
        context,
        system: system,
        env: env,
        id: 'apply:${kind.name}:$ns/$name',
        label: 'Change $name',
        confirm:
            'The ${kind.one} in ${env.name}${ns.isEmpty ? '' : ', namespace $ns'} becomes what this text says. '
            'What runs from it may start again',
        confirmLabel: 'Apply',
        done: '$name changed',
        run: (client) async {
          // The cluster checks it first, so half a change never lands.
          var yaml = text;
          try {
            await kubePut(client, path, yaml, dryRun: true);
          } on ServerException catch (e) {
            if (e.status != 409) rethrow;
            // The cluster counts its own notes on the state as a change too.
            // Then the text still fits, only not to that count.
            final now = J.of(await client.get(path)), then = opened ?? const J({});
            if (!sameWish(now, then)) {
              throw ClientException(
                'Someone changed $name meanwhile. Copy your text, open it again and put it in there',
              );
            }
            String version(J o) => o.obj('metadata').str('resourceVersion');
            yaml = yaml.replaceFirst(
              RegExp('^(\\s*resourceVersion:).*\$', multiLine: true),
              '  resourceVersion: "${version(now)}"',
            );
            await kubePut(client, path, yaml, dryRun: true);
          }
          await kubePut(client, path, yaml);
          return null;
        },
      ),
    ),
  );
}

class DescribeScreen extends ConsumerWidget {
  const DescribeScreen({
    super.key,
    required this.system,
    required this.env,
    required this.kind,
    required this.namespace,
    required this.name,
  });

  final String system;
  final Env env;
  final Kind kind;
  final String namespace;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo('/describe');
    final query = {'name': name, 'kind': kind.name, if (namespace.isNotEmpty) 'namespace': namespace};
    final value = watchGet(ref, system, path, query);
    final text = J.of(value.value).str('describe', J.of(value.value).str('Describe'));
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Ic.copy, size: 20),
            onPressed: text.isEmpty ? null : () => copyToClipboard(context, text, what: 'Description'),
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, _) => SingleChildScrollView(
          padding: pagePadding,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(text, style: monoStyle(context, size: 11.5)),
          ),
        ),
      ),
    );
  }
}

/// What happened in the cluster lately.
class KubeEventsScreen extends ConsumerWidget {
  const KubeEventsScreen({
    super.key,
    required this.system,
    required this.env,
    this.namespace = '',
    this.title = 'Events',
    this.about = const {},
  });

  final String system;
  final Env env;
  final String namespace;
  final String title;

  /// Only events of these objects, by their id or name.
  final Set<String> about;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = env.kubeInfo(namespace.isEmpty ? '/events' : '/namespaces/$namespace/events');
    final value = watchGet(ref, system, path);
    return Scaffold(
      appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path),
        builder: (context, data) {
          final all = eventsAbout(jList(data), about);
          return RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path),
            child: ListView(
              padding: pagePadding,
              children: [
                if (all.isEmpty)
                  const NothingHere('No events', message: 'A cluster forgets them after an hour or so')
                else
                  EventsPanel(all.take(300).toList(), names: about.length != 1),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _eventTime(J e) {
  for (final k in ['lastTimestamp', 'eventTime', 'firstTimestamp']) {
    if (kubeTime(e.str(k)) != null) return e.str(k);
  }
  return '';
}

/// The events of some objects, newest first.
List<J> eventsAbout(List<J> all, Set<String> about) => [
  for (final e in all)
    if (about.isEmpty ||
        about.contains(e.obj('involvedObject').str('uid')) ||
        about.contains(e.obj('involvedObject').str('name')))
      e,
]..sort((a, b) => (kubeTime(_eventTime(b)) ?? 0).compareTo(kubeTime(_eventTime(a)) ?? 0));

class EventsPanel extends StatelessWidget {
  const EventsPanel(this.events, {super.key, this.names = true});

  final List<J> events;

  /// Whether to say what each one is about.
  final bool names;

  @override
  Widget build(BuildContext context) => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (i, e) in events.indexed) ...[
          if (i > 0) const Divider(indent: Space.x4),
          Padding(
            padding: const EdgeInsets.all(Space.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(reasonWords(e.str('reason')), style: context.text.bodyMedium)),
                    if (e.str('type') == 'Warning')
                      const StatusLabel('', text: 'Warning', tone: Tone.warning, dense: true),
                  ],
                ),
                Text(
                  dots([
                    if (names) e.obj('involvedObject').str('name'),
                    age(_eventTime(e)),
                    if (e.integer('count') > 1) '${e.integer('count')} times',
                  ]),
                  style: context.text.bodySmall!.copyWith(color: context.palette.textMuted),
                ),
                const SizedBox(height: Space.x1),
                Text(e.str('message'), style: context.text.bodySmall),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

/// Reads one object for a form or a step.
Future<J> readObject(SystemClient client, Env env, Kind kind, String ns, String name) async =>
    J.of(await client.get(env.kube(kind.path(ns, name))));
