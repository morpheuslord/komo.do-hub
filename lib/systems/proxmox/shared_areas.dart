import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/widgets/status.dart';
import '../areas/area.dart';
import '../forms/form_model.dart';
import 'words.dart';

/// Areas that two or all three Proxmox products have, each at its own path.

const mailGroup = FormGroup('Recipients', ['mailto-user', 'mailto']);

Area notificationTargets(String base) => Area(
  'Targets',
  Ic.bell,
  '$base/targets',
  subtitle: 'Mail, Gotify, webhooks',
  item: '$base/endpoints/{type}/{name}',
  name: (j) => j.str('name'),
  idKey: 'name',
  line: (j) => dots([_endpointKinds[j.str('type')] ?? j.str('type'), first(j.str('comment'))]),
  state: (j) => onOff(j, disable: 'disable'),
  types: _endpointKinds,
  pathOfType: (t) => '$base/endpoints/$t',
  createLabel: 'Add target',
  typeOf: (j) => j.str('type'),
  open: (system, place, j) => endpointArea(base, j.str('type')).itemPage(system, {...place, 'name': j.str('name')}, j),
  create: endpointPlan,
  empty: 'No targets yet',
);

const endpointPlan = FormPlan(
  groups: [
    FormGroup('Where to', ['name', 'server', 'mode', 'port', 'username', 'password', 'token', 'url', 'method']),
    mailGroup,
    FormGroup('Message', ['from-address', 'author', 'header', 'body', 'secret']),
    FormGroup('About it', ['comment', 'disable']),
  ],
);

const _endpointKinds = {
  'sendmail': 'Mail, sent by this server',
  'smtp': 'Mail, through an SMTP server',
  'gotify': 'Gotify',
  'webhook': 'Webhook',
};

Area endpointArea(String base, String kind) => Area(
  _endpointKinds[kind] ?? kind,
  Ic.bell,
  '$base/endpoints/$kind',
  item: '$base/endpoints/$kind/{name}',
  create: endpointPlan,
  steps: [
    AreaStep('Send a test', Ic.send, 'POST', '$base/targets/{name}/test', done: 'Test message sent', primary: true),
  ],
  deleteText: (j) =>
      'Nothing is sent to “${j.str('name')}” any more. Rules that name it have no target left, and one that came with '
      'the server goes back to how it was',
);

Area notificationMatchers(String base) => Area(
  'Rules',
  Ic.listFilter,
  '$base/matchers',
  subtitle: 'Which message goes to which target',
  create: const FormPlan(
    groups: [
      FormGroup('Rule', ['name', 'target', 'mode', 'invert-match']),
      FormGroup('What it matches', ['match-severity', 'match-field', 'match-calendar', 'expression']),
      FormGroup('About it', ['comment', 'disable']),
    ],
  ),
  createLabel: 'Add rule',
  line: (j) => dots(['To ${j.strs('target').join(', ')}', first(j.str('comment'))]),
  state: (j) => onOff(j, disable: 'disable'),
  empty: 'No rules yet',
);

/// Rules of a firewall, in the order they are tried.
Area firewallRules(String path, {String? item, String title = 'Rules'}) => Area(
  title,
  Ic.shield,
  path,
  item: item ?? '$path/{pos}',
  idKey: 'pos',
  subtitle: 'What may come in and go out',
  note: 'The first rule that matches decides. A new rule goes to the top',
  name: (j) {
    final kind = j.str('type');
    if (kind == 'group') return 'Group ${j.str('action')}';
    return dots(['${kind.toUpperCase()} ${j.str('action')}', j.str('macro'), j.str('proto')]);
  },
  line: (j) => dots([
    if (j.str('source').isNotEmpty) 'from ${j.str('source')}',
    if (j.str('dest').isNotEmpty) 'to ${j.str('dest')}',
    if (j.str('dport').isNotEmpty) 'port ${j.str('dport')}',
    if (j.str('iface').isNotEmpty) j.str('iface'),
    first(j.str('comment')),
  ]),
  state: (j) => j.obj('errors').raw.isNotEmpty
      ? ('Has an error', Tone.danger)
      : flag(j, 'enable')
      ? ('On', j.str('action') == 'ACCEPT' || j.str('type') == 'group' ? Tone.success : Tone.warning)
      : ('Off', Tone.idle),
  preset: const {'enable': '1', 'type': 'in', 'action': 'ACCEPT'},
  create: rulePlan,
  createLabel: 'Add rule',
  empty: 'No rules',
  steps: [
    AreaStep(
      'Turn on',
      Ic.power,
      'PUT',
      item ?? '$path/{pos}',
      values: (j) => {'enable': 1, 'digest': j.strOrNull('digest')},
      when: (j) => !flag(j, 'enable'),
      primary: true,
    ),
    AreaStep(
      'Turn off',
      Ic.powerOff,
      'PUT',
      item ?? '$path/{pos}',
      values: (j) => {'enable': 0, 'digest': j.strOrNull('digest')},
      when: (j) => flag(j, 'enable'),
    ),
    AreaStep(
      'Move up',
      Ic.arrowUp,
      'PUT',
      item ?? '$path/{pos}',
      values: (j) => {'moveto': j.integer('pos') - 1, 'digest': j.strOrNull('digest')},
      when: (j) => j.integer('pos') > 0,
      done: 'Moved',
    ),
    AreaStep(
      'Move down',
      Ic.arrowDown,
      'PUT',
      item ?? '$path/{pos}',
      values: (j) => {'moveto': j.integer('pos') + 2, 'digest': j.strOrNull('digest')},
      done: 'Moved',
    ),
    AreaStep(
      'Copy',
      Ic.copyPlus,
      'POST',
      path,
      plan: rulePlan,
      preset: (j) => {
        for (final e in j.raw.entries)
          if (!const {'pos', 'digest', 'errors', 'ipversion'}.contains(e.key)) e.key: '${e.value}',
      },
      submit: 'Add the copy',
    ),
  ],
  deleteText: (_) => 'The rule is removed at once. What it let through or held back is decided by the rules after it',
);

final rulePlan = FormPlan(
  groups: const [
    FormGroup('Rule', ['type', 'action', 'enable', 'macro']),
    FormGroup('Traffic', ['proto', 'source', 'dest', 'dport', 'sport', 'iface']),
    FormGroup('About it', ['comment', 'log']),
  ],
  hidden: const {'moveto', 'pos'},
  tweaks: {
    'enable': (f) => f.copyWith(label: 'On', options: const ['1', '0'], optionLabels: const {'1': 'On', '0': 'Off'}),
    'type': (f) => f.copyWith(
      label: 'Direction',
      optionLabels: const {
        'in': 'Coming in',
        'out': 'Going out',
        'forward': 'Passing through',
        'group': 'A security group',
      },
    ),
    'action': (f) => f.copyWith(
      help: 'ACCEPT lets it through, DROP ignores it, REJECT answers with a no. For a group: its name',
      hint: 'ACCEPT',
    ),
  },
  pickers: {
    'action': (s) async => [
      const Choice('ACCEPT', label: 'Accept', detail: 'Let it through'),
      const Choice('DROP', label: 'Drop', detail: 'Ignore it without an answer'),
      const Choice('REJECT', label: 'Reject', detail: 'Answer that it isn’t allowed'),
      if (s.client.profile.type == 'pve')
        for (final g in jList(await s.client.get('/cluster/firewall/groups')))
          Choice(g.str('group'), detail: 'Security group ${g.str('comment')}'),
    ],
  },
);

/// A group or set is changed by making it again with its old name.
AreaStep renameStep(String path, String key) => AreaStep(
  'Name and comment',
  Ic.pencil,
  'POST',
  path,
  plan: const FormPlan(
    hidden: {'rename', 'digest'},
    note: 'Rules that use the old name have to be changed after a rename',
  ),
  preset: (j) => {key: j.str(key), 'comment': j.str('comment')},
  values: (j) => {'rename': j.str(key)},
  submit: 'Save',
);

Area firewallAliases(String base) => Area(
  'Aliases',
  Ic.tag,
  '$base/aliases',
  subtitle: 'Names for addresses',
  line: (j) => dots([j.str('cidr'), first(j.str('comment'))]),
  create: const FormPlan(),
  createLabel: 'Add alias',
  empty: 'No aliases',
  deleteText: (j) => 'Rules that use “${j.str('name')}” stop working until they name something else',
);

Area firewallSets(String base) => Area(
  'IP sets',
  Ic.boxes,
  '$base/ipset',
  subtitle: 'Groups of addresses for rules',
  item: '$base/ipset/{name}',
  reads: false,
  edits: false,
  line: (j) => first(j.str('comment')),
  create: const FormPlan(hidden: {'rename'}),
  createLabel: 'Add set',
  empty: 'No sets',
  steps: [renameStep('$base/ipset', 'name')],
  deletePlan: const FormPlan(),
  deleteText: (j) => 'Rules that use “${j.str('name')}” stop working until they name something else',
  children: [
    Area(
      'Addresses',
      Ic.network,
      '$base/ipset/{name}',
      item: '$base/ipset/{name}/{cidr}',
      idKey: 'cidr',
      name: (j) => '${flag(j, 'nomatch') ? 'Not ' : ''}${j.str('cidr')}',
      line: (j) => first(j.str('comment')),
      create: const FormPlan(),
      createLabel: 'Add address',
      empty: 'The set is empty',
    ),
  ],
);

Area acmeAccounts(String base) => Area(
  'ACME accounts',
  Ic.badgeCheck,
  '$base/account',
  subtitle: 'Free certificates, for example from Let’s Encrypt',
  item: '$base/account/{name}',
  create: FormPlan(
    note: 'Sending the address of the terms of service means that you accept them',
    groups: const [
      FormGroup('Account', ['name', 'contact', 'directory', 'tos_url']),
      FormGroup('With an account key from the provider', [
        'eab-kid',
        'eab-hmac-key',
        'eab_kid',
        'eab_hmac_key',
      ], open: false),
    ],
    pickers: {
      'directory': (s) async => [
        for (final d in jList(await s.client.get('$base/directories'))) Choice(d.str('url'), label: d.str('name')),
      ],
      'tos_url': (s) async {
        final url = '${await s.client.get('$base/tos', query: {'directory': s['directory']})}';
        return [if (url.startsWith('http')) Choice(url, detail: 'Read it before you accept it')];
      },
    },
  ),
  createLabel: 'Register account',
  deleteText: (_) => 'The account is closed at the provider for good. Certificates can’t be renewed with it any more',
  typedDelete: true,
  empty: 'No accounts yet',
);

Area acmePlugins(String base) => Area(
  'ACME DNS plugins',
  Ic.globe,
  '$base/plugins',
  subtitle: 'Prove a name through your DNS provider',
  item: '$base/plugins/{id}',
  idOf: (j) => j.str('plugin', j.str('id')),
  name: (j) => j.str('plugin', j.str('id')),
  line: (j) => dots([j.str('type'), j.str('api')]),
  hidden: const {'data'},
  create: FormPlan(
    note: 'The data is one KEY=value per line, as the provider’s plugin wants them',
    tweaks: {'data': (f) => f.copyWith(multiline: true, secret: true)},
    pickers: {
      'api': (s) async => [
        for (final d in jList(await s.client.get('$base/challenge-schema')))
          Choice(d.str('id'), label: d.str('name', d.str('id'))),
      ],
    },
  ),
  preset: const {'type': 'dns'},
  createLabel: 'Add plugin',
  prepare: encodeAcmeData,
  editInitial: (j) => {...j.raw, 'data': decodeAcmeData(j.str('data'))},
  empty: 'No plugins yet',
);

/// Roles are only made on Proxmox VE. The others have fixed ones.
Area roles({required bool editable}) => Area(
  'Roles',
  Ic.idCard,
  '/access/roles',
  item: editable ? '/access/roles/{roleid}' : null,
  idKey: 'roleid',
  reads: false,
  edits: editable,
  deletes: editable,
  name: (j) => j.str('roleid'),
  line: (j) => dots([
    if (flag(j, 'special')) 'Built in',
    j.strs('privs').isEmpty ? j.str('privs').replaceAll(',', ', ') : j.strs('privs').join(', '),
  ]),
  create: editable ? const FormPlan(hidden: {'append'}) : null,
  createLabel: 'Add role',
  shown: {'privs': (v, _) => v is List ? v.join(', ') : '$v'.replaceAll(',', ', ')},
  deleteText: (_) => 'Permissions that use this role stop giving any rights',
);
