import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_name.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'words.dart';

/// Changelogs of several packages, the way a node groups them.
class ChangelogsScreen extends ConsumerWidget {
  const ChangelogsScreen({
    super.key,
    required this.system,
    required this.path,
    required this.title,
    this.query = const {},
  });

  final String system;
  final String path;
  final String title;
  final Map<String, Object?> query;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SystemBody(
      system: system,
      value: watchGet(ref, system, path, query),
      onRetry: () => refreshGet(ref, system, path, query),
      builder: (context, data) {
        final groups = jList(data);
        if (groups.isEmpty) return const EmptyState(icon: Ic.scrollText, title: 'No changelogs');
        return SelectionArea(
          child: ListView.builder(
            padding: pagePadding,
            itemCount: groups.length,
            itemBuilder: (context, i) {
              final g = groups[i], entries = g.objs('entries');
              final names = g.objs('packages').map((p) => p.str('package')).where((n) => n.isNotEmpty).join(', ');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageHeader(g.str('source', g.str('package', names))),
                  for (final e in entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x3),
                      child: Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(dots([e.str('version'), e.str('date')]), style: context.text.titleSmall),
                            const SizedBox(height: Space.x2),
                            Text(e.str('changes').trimRight(), style: monoStyle(context, size: 11.5)),
                          ],
                        ),
                      ),
                    ),
                  if (entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.x3),
                      child: Text(g.str('error', 'No entries'), style: context.text.bodySmall),
                    ),
                ],
              );
            },
          ),
        );
      },
    ),
  );
}

/// Who and what asked a server most.
class AccessStatsScreen extends ConsumerWidget {
  const AccessStatsScreen({super.key, required this.system, required this.node});
  final String system;
  final String node;

  static const _parts = {
    'auth-ids': 'By account',
    'clients': 'By address',
    'path-groups': 'By what was asked',
    'statuses': 'By answer',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/nodes/$node/access-log/stats';
    const query = {'top': 25};
    return Scaffold(
      appBar: AppBar(title: const Text('Requests counted')),
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, path, query),
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, data) {
          final j = J.of(data), total = j.obj('total');
          String errors(J r) {
            final n = r.integer('client-errors') + r.integer('server-errors');
            return n == 0 ? '' : '$n with errors';
          }

          return ListView(
            padding: pagePadding,
            children: [
              FactsPanel([
                ('Requests', '${total.integer('requests')}'),
                if (errors(total).isNotEmpty) ('Refused or failed', errors(total)),
                ('Since', when(j, 'since')),
                ('Without a sign-in', '${total.integer('unauthenticated')}'),
              ]),
              if (j.raw['complete'] == false)
                const Padding(
                  padding: EdgeInsets.only(top: Space.x3),
                  child: InlineNotice('The log is long: only its newest part is counted', tone: NoticeTone.info),
                ),
              for (final p in _parts.entries)
                if (j.obj(p.key).objs('rows').isNotEmpty) ...[
                  PageHeader(p.value),
                  LinkPanel([
                    for (final r in j.obj(p.key).objs('rows'))
                      LinkRow(
                        null,
                        r.str('key', p.key == 'auth-ids' ? 'Nobody signed in' : 'Unknown'),
                        null,
                        subtitle: errors(r).isEmpty ? null : errors(r),
                        trailing: '${r.integer('requests')}',
                      ),
                  ]),
                ],
            ],
          );
        },
      ),
    );
  }
}

/// What the nodes say about one thing of the network, node by node.
class NodeRowsScreen extends ConsumerWidget {
  const NodeRowsScreen({
    super.key,
    required this.system,
    required this.title,
    required this.parts,
    this.nodes = '/nodes',
    this.base = '/nodes',
  });

  final String system;
  final String title;

  /// Where the nodes are listed, and what stands before their name.
  final String nodes;
  final String base;

  /// The heading, the path below the node and how a row reads.
  final List<(String, String, (String, String) Function(J row))> parts;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SystemBody(
      system: system,
      value: watchGet(ref, system, nodes),
      builder: (context, data) => ListView(
        padding: pagePadding,
        children: [
          for (final n in jList(data))
            for (final (heading, path, words) in parts) ...[
              PageHeader('${n.str('node')}: $heading'),
              Consumer(
                builder: (context, ref, _) {
                  final v = watchGet(ref, system, '$base/${Uri.encodeComponent(n.str('node'))}$path');
                  if (v.hasError) return Text(describeError(v.error!).$2, style: context.text.bodySmall);
                  if (!v.hasValue) return const LinearProgressIndicator(minHeight: 2);
                  final rows = jList(v.value);
                  if (rows.isEmpty) return Text('Nothing here', style: context.text.bodySmall);
                  return LinkPanel([
                    for (final r in rows)
                      LinkRow(null, words(r).$1, null, subtitle: words(r).$2.isEmpty ? null : words(r).$2),
                  ]);
                },
              ),
            ],
        ],
      ),
    ),
  );
}

/// The live state of a zone: its VNets, bridges and, for EVPN, its routes.
PageEntry zoneState(String zoneKey) => PageEntry('On the nodes now', Ic.activity, (s, p) {
  final z = '/sdn/zones/${Uri.encodeComponent(p[zoneKey]!)}';
  return NodeRowsScreen(
    system: s,
    title: p[zoneKey]!,
    parts: [
      ('VNets', '$z/content', (r) => (r.str('vnet'), dots([r.str('status'), r.str('statusmsg')]))),
      (
        'bridges',
        '$z/bridges',
        (r) => (r.str('name'), r.objs('ports').map((x) => dots([x.str('name'), x.str('vmid')])).join(', ')),
      ),
      ('routes', '$z/ip-vrf', routeWords),
    ],
  );
}, reads: '/nodes/{node}/sdn/zones/{zone}/content');

(String, String) routeWords(J r) =>
    (r.str('ip'), dots(['by ${r.strs('nexthops').join(', ')}', r.str('protocol'), 'metric ${r.str('metric')}']));

(String, String) macWords(J r) => (r.str('ip', r.str('mac')), dots([r.str('mac'), 'by ${r.str('nexthop')}']));

final vnetState = PageEntry(
  'Addresses learned',
  Ic.activity,
  (s, p) => NodeRowsScreen(
    system: s,
    title: p['vnet']!,
    parts: [('addresses', '/sdn/vnets/${Uri.encodeComponent(p['vnet']!)}/mac-vrf', macWords)],
  ),
  reads: '/nodes/{node}/sdn/vnets/{vnet}/mac-vrf',
);

final fabricState = PageEntry('On the nodes now', Ic.activity, (s, p) {
  final f = '/sdn/fabrics/${Uri.encodeComponent(p['id']!)}';
  return NodeRowsScreen(
    system: s,
    title: p['id']!,
    parts: [
      (
        'neighbors',
        '$f/neighbors',
        (r) => (r.str('neighbor', r.str('name')), dots([r.str('status'), r.str('uptime')])),
      ),
      ('interfaces', '$f/interfaces', (r) => (r.str('name'), dots([r.str('state'), r.str('type')]))),
      ('routes', '$f/routes', (r) => (r.str('route'), 'by ${r.strs('via').join(', ')}')),
    ],
  );
}, reads: '/nodes/{node}/sdn/fabrics/{fabric}/neighbors');

const _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

/// The secret of an authenticator: 160 random bits, as such apps take them.
String newTotpSecret([Random? random]) {
  final r = random ?? Random.secure();
  return [for (var i = 0; i < 32; i++) _letters[r.nextInt(32)]].join();
}

/// The address an authenticator app and the server understand.
String totpAddress({required String secret, required String user, required String issuer}) =>
    'otpauth://totp/${Uri.encodeComponent('$issuer:$user')}?secret=$secret&issuer=${Uri.encodeComponent(issuer)}'
    '&algorithm=SHA1&digits=6&period=30';

/// Adds an authenticator app to an account. The secret is made here, shown
/// for the person to put in their app, and forgotten with this page.
class AddAuthenticatorScreen extends StatefulWidget {
  const AddAuthenticatorScreen({super.key, required this.system, required this.user});
  final String system;
  final String user;

  @override
  State<AddAuthenticatorScreen> createState() => _AddAuthenticatorScreenState();
}

class _AddAuthenticatorScreenState extends State<AddAuthenticatorScreen> {
  final _secret = newTotpSecret();
  late final _address = totpAddress(secret: _secret, user: widget.user, issuer: '$appName ${widget.user}');

  @override
  Widget build(BuildContext context) {
    final grouped = [for (var i = 0; i < _secret.length; i += 4) _secret.substring(i, i + 4)].join(' ');
    return FieldsFormScreen(
      system: widget.system,
      title: 'Add an authenticator',
      submit: 'Turn it on',
      top: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Add an account in your authenticator app with this key, then enter the code it shows. The key is shown '
              'only now, and this app doesn’t keep it.',
              style: context.text.bodyMedium,
            ),
            const SizedBox(height: Space.x3),
            Text(grouped, style: monoStyle(context, size: 15)),
            const SizedBox(height: Space.x3),
            Wrap(
              spacing: Space.x2,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Ic.copy, size: 16),
                  label: const Text('Copy the key'),
                  onPressed: () => _copy(_secret, 'Key'),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Ic.link, size: 16),
                  label: const Text('Copy as a link'),
                  onPressed: () => _copy(_address, 'Link'),
                ),
              ],
            ),
          ],
        ),
      ),
      fields: const [
        FieldSpec('description', label: 'Name of it', hint: 'My phone', optional: false),
        FieldSpec('value', label: 'Code from the app', hint: '123456', optional: false),
        FieldSpec(
          'password',
          label: 'Password you are signed in with',
          help: 'The server asks for it again. root on the server itself needs none',
          secret: true,
        ),
      ],
      onSubmit: (context, v) => runCall(
        context,
        system: widget.system,
        verb: 'POST',
        path: '/access/tfa/${Uri.encodeComponent(widget.user)}',
        values: {'type': 'totp', 'totp': _address, ...v, 'value': '${v['value']}'.replaceAll(' ', '')},
        label: 'Add the authenticator',
        done: 'From now on a sign-in asks for its code',
      ),
    );
  }

  void _copy(String text, String what) =>
      copyToClipboard(context, text, what: what, secret: true, clearAfter: const Duration(minutes: 1));
}

/// The second factors of an account.
final twoFactor = Area(
  'Two-factor',
  Ic.smartphone,
  '/access/tfa/{userid}',
  item: '/access/tfa/{userid}/{id}',
  name: (j) => j.str('description').isEmpty ? j.str('type') : j.str('description'),
  line: (j) => dots([_factors[j.str('type')] ?? j.str('type'), when(j, 'created')]),
  state: (j) => onOff(j, enable: 'enable'),
  empty: 'No second factor',
  tools: [
    AreaStep.open(
      'Add an authenticator',
      Ic.smartphone,
      (s, p, _) => AddAuthenticatorScreen(system: s, user: p['userid']!),
    ),
    AreaStep(
      'Make recovery keys',
      Ic.key,
      'POST',
      '/access/tfa/{userid}',
      plan: const FormPlan(
        hidden: {'type', 'totp', 'value', 'challenge', 'description'},
        note: 'Each key signs in once. They are shown one time, so write them down',
      ),
      values: (_) => const {'type': 'recovery'},
      submit: 'Make them',
      answer: _recovery,
    ),
  ],
  deletePlan: const FormPlan(),
  deleteText: (_) => 'The next sign-in no longer asks for it. Without any factor left the password is enough',
);

const _factors = {
  'totp': 'Authenticator app',
  'recovery': 'Recovery keys',
  'webauthn': 'Passkey or security key',
  'u2f': 'Security key',
  'yubico': 'YubiKey',
};

String? _recovery(Object? a) {
  final keys = a is Map ? a['recovery'] : null;
  return keys is List ? keys.join('\n') : null;
}
