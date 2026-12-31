import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../forms/field_spec.dart';
import '../forms/fields_form_screen.dart';
import '../forms/form_model.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/transfer.dart';
import 'environment_areas.dart' show sendTlsFile;

const _ways = {
  '1': 'Portainer’s own accounts',
  '2': 'LDAP or Active Directory',
  '3': 'OAuth, such as Google or GitHub',
};
const _lifetimes = {
  '30m': '30 minutes',
  '1h': '1 hour',
  '4h': '4 hours',
  '8h': '8 hours',
  '24h': '1 day',
  '168h': '1 week',
  '720h': '1 month',
  '4320h': '6 months',
  '8640h': '1 year',
};

/// Opens a form for some of Portainer's settings and saves only what it has.
Future<void> _settingsForm(
  BuildContext context, {
  required String system,
  required String title,
  required List<FieldSpec> fields,
  required Map<String, Object?> preset,
  required Map<String, Object?> Function(Map<String, Object?> v) body,
  String? note,
  String? confirm,
  String? typeKey,
}) => openPage<void>(
  context,
  FieldsFormScreen(
    system: system,
    title: title,
    submit: 'Save',
    fields: fields,
    preset: preset,
    typeKey: typeKey,
    plan: FormPlan(note: note),
    onSubmit: (context, v) => runCall(
      context,
      system: system,
      verb: 'PUT',
      path: '/settings',
      values: body(v),
      label: 'Save $title',
      confirm: confirm,
      confirmLabel: 'Save',
      done: 'Saved',
    ),
  ),
);

String _t(Map<String, Object?> v, String k) => '${v[k] ?? ''}'.trim();

/// A page about the settings, once they are read.
class _SettingsPage extends ConsumerWidget {
  const _SettingsPage({required this.system, required this.title, required this.children});

  final String system;
  final String title;
  final List<Widget> Function(BuildContext context, J s) children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/settings');
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/settings'),
        builder: (context, data) => ListView(padding: pagePadding, children: children(context, J.of(data))),
      ),
    );
  }
}

/// How Portainer itself works.
class GeneralSettings extends StatelessWidget {
  const GeneralSettings({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => _SettingsPage(
    system: system,
    title: 'General settings',
    children: (context, s) {
      final labels = s.objs('BlackListedLabels');
      Future<bool> hide(List<J> all, String done) => runCall(
        context,
        system: system,
        verb: 'PUT',
        path: '/settings',
        values: {
          'BlackListedLabels': [
            for (final l in all) {'name': l.str('name'), 'value': l.str('value')},
          ],
        },
        label: 'Change the hidden containers',
        done: done,
      );
      return [
        LinkPanel([
          LinkRow(
            Ic.settings2,
            'Portainer',
            () => _settingsForm(
              context,
              system: system,
              title: 'Portainer',
              fields: const [
                FieldSpec(
                  'SnapshotInterval',
                  label: 'Look at every environment every',
                  hint: '5m',
                  optional: false,
                  help: 'Numbers and lists for places that can’t be reached come from this look',
                ),
                FieldSpec(
                  'EdgeAgentCheckinInterval',
                  label: 'Edge agents call in every so many seconds',
                  kind: FieldKind.integer,
                  min: 1,
                ),
                FieldSpec('LogoURL', label: 'Address of an own logo'),
                FieldSpec(
                  'TemplatesURL',
                  label: 'Address of the app templates',
                  help: 'Portainer’s own list when empty',
                ),
                FieldSpec('ForceSecureCookies', label: 'Sign-in only over HTTPS', kind: FieldKind.boolean),
                FieldSpec(
                  'stacks',
                  label: 'Stacks can be made',
                  kind: FieldKind.boolean,
                  help: 'Off hides making and changing stacks in clusters from everyone',
                ),
              ],
              preset: {
                'SnapshotInterval': s.str('SnapshotInterval'),
                'EdgeAgentCheckinInterval': s.integer('EdgeAgentCheckinInterval', 5),
                'LogoURL': s.str('LogoURL'),
                'TemplatesURL': s.str('TemplatesURL'),
                'ForceSecureCookies': s.boolean('ForceSecureCookies'),
                'stacks': !s.obj('GlobalDeploymentOptions').boolean('hideStacksFunctionality'),
              },
              body: (v) => {
                'SnapshotInterval': _t(v, 'SnapshotInterval'),
                'EdgeAgentCheckinInterval': int.tryParse(_t(v, 'EdgeAgentCheckinInterval')) ?? 5,
                'LogoURL': _t(v, 'LogoURL'),
                'TemplatesURL': _t(v, 'TemplatesURL'),
                'ForceSecureCookies': v['ForceSecureCookies'] == true,
                'GlobalDeploymentOptions': {
                  ...s.obj('GlobalDeploymentOptions').raw,
                  'hideStacksFunctionality': v['stacks'] != true,
                },
              },
            ),
            subtitle: 'Looks every ${s.str('SnapshotInterval')}',
          ),
          LinkRow(
            Ic.shipWheel,
            'Kubernetes',
            () => _settingsForm(
              context,
              system: system,
              title: 'Kubernetes',
              fields: const [
                FieldSpec(
                  'HelmRepositoryURL',
                  label: 'Helm repository for everyone',
                  hint: 'https://charts.example.com',
                ),
                FieldSpec(
                  'KubeconfigExpiry',
                  label: 'A downloaded kubeconfig works for',
                  kind: FieldKind.choice,
                  options: ['24h', '168h', '720h', '8640h', '0'],
                  optionLabels: {'24h': '1 day', '168h': '1 week', '720h': '1 month', '8640h': '1 year', '0': 'Always'},
                ),
                FieldSpec('KubectlShellImage', label: 'Image of the kubectl shell'),
              ],
              preset: {
                'HelmRepositoryURL': s.str('HelmRepositoryURL'),
                'KubeconfigExpiry': s.str('KubeconfigExpiry', '0'),
                'KubectlShellImage': s.str('KubectlShellImage'),
              },
              body: (v) => {
                for (final k in ['HelmRepositoryURL', 'KubeconfigExpiry', 'KubectlShellImage']) k: _t(v, k),
              },
            ),
            subtitle: s.str('HelmRepositoryURL'),
          ),
          LinkRow(
            Ic.radioTower,
            'Edge compute',
            () => _settingsForm(
              context,
              system: system,
              title: 'Edge compute',
              fields: const [
                FieldSpec('on', label: 'Manage stacks and jobs on edge agents', kind: FieldKind.boolean),
                FieldSpec(
                  'enforce',
                  label: 'Only let agents in with the ID that Portainer gave',
                  kind: FieldKind.boolean,
                ),
              ],
              preset: {'on': s.boolean('EnableEdgeComputeFeatures'), 'enforce': s.boolean('EnforceEdgeID')},
              body: (v) => {'EnableEdgeComputeFeatures': v['on'] == true, 'EnforceEdgeID': v['enforce'] == true},
            ),
            subtitle: s.boolean('EnableEdgeComputeFeatures') ? 'On' : 'Off',
          ),
        ]),
        PageHeader(
          'Hidden containers',
          trailing: TextButton(
            onPressed: () => openPage<void>(
              context,
              FieldsFormScreen(
                system: system,
                title: 'Hide containers',
                submit: 'Hide',
                fields: const [
                  FieldSpec('name', label: 'Label', hint: 'com.example.hide', optional: false),
                  FieldSpec('value', label: 'Value', optional: false),
                ],
                plan: const FormPlan(note: 'Containers with this label don’t show for anyone, not in Portainer either'),
                onSubmit: (context, v) => hide([
                  ...labels,
                  J({'name': _t(v, 'name'), 'value': _t(v, 'value')}),
                ], 'Containers with ${_t(v, 'name')} are hidden'),
              ),
            ),
            child: const Text('Add'),
          ),
        ),
        if (labels.isEmpty)
          const NothingHere('None')
        else
          LinkPanel([
            for (final l in labels)
              LinkRow(
                Ic.eyeOff,
                '${l.str('name')}=${l.str('value')}',
                () => hide([
                  for (final o in labels)
                    if (!identical(o, l)) o,
                ], 'They show again'),
                trailing: 'Show again',
              ),
          ]),
      ];
    },
  );
}

/// How people sign in to Portainer.
class SignInSettings extends StatelessWidget {
  const SignInSettings({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => _SettingsPage(
    system: system,
    title: 'How people sign in',
    children: (context, s) {
      final way = '${s.integer('AuthenticationMethod', 1)}';
      return [
        FactsPanel([
          ('Way', _ways[way] ?? way),
          ('Signed in for', _lifetimes[s.str('UserSessionTimeout')] ?? s.str('UserSessionTimeout')),
        ]),
        const SizedBox(height: Space.x4),
        LinkPanel([
          LinkRow(
            Ic.clock,
            'How long a sign-in lasts',
            () => _settingsForm(
              context,
              system: system,
              title: 'How long a sign-in lasts',
              fields: const [
                FieldSpec(
                  'UserSessionTimeout',
                  label: 'Signed in for',
                  kind: FieldKind.choice,
                  options: ['30m', '1h', '4h', '8h', '24h', '168h', '720h', '4320h', '8640h'],
                  optionLabels: _lifetimes,
                  optional: false,
                ),
              ],
              preset: {'UserSessionTimeout': s.str('UserSessionTimeout', '8h')},
              body: (v) => {'UserSessionTimeout': _t(v, 'UserSessionTimeout')},
            ),
          ),
          LinkRow(
            Ic.keyRound,
            _ways['1']!,
            () => _settingsForm(
              context,
              system: system,
              title: 'Own accounts',
              fields: const [
                FieldSpec(
                  'length',
                  label: 'Shortest password',
                  kind: FieldKind.integer,
                  min: 1,
                  max: 18,
                  optional: false,
                  help: 'Portainer advises 12 characters or more',
                ),
              ],
              preset: {'length': s.obj('InternalAuthSettings').integer('RequiredPasswordLength', 12)},
              note: way == '1' ? null : 'Saving this makes people sign in with Portainer’s own accounts again',
              confirm: way == '1' ? null : 'People who came in with ${_ways[way]} can’t sign in any more',
              body: (v) => {
                'AuthenticationMethod': 1,
                'InternalAuthSettings': {'RequiredPasswordLength': int.tryParse(_t(v, 'length')) ?? 12},
              },
            ),
            subtitle: way == '1' ? 'In use' : null,
          ),
          LinkRow(
            Ic.users,
            _ways['2']!,
            () => openPage<void>(context, _LdapForm(system: system, settings: s)),
            subtitle: way == '2' ? 'In use' : null,
          ),
          LinkRow(Ic.globe, _ways['3']!, () => _oauth(context, s, way == '3'), subtitle: way == '3' ? 'In use' : null),
        ]),
        const SizedBox(height: Space.x3),
        Text(
          'The first account always signs in with its own password, so a wrong setting here doesn’t lock you out.',
          style: context.text.bodySmall,
        ),
      ];
    },
  );

  Future<void> _oauth(BuildContext context, J s, bool used) {
    final o = s.obj('OAuthSettings');
    const texts = {
      'ClientID': 'Client ID',
      'AuthorizationURI': 'Address to sign in at',
      'AccessTokenURI': 'Address that gives the token',
      'ResourceURI': 'Address that tells who it is',
      'RedirectURI': 'Portainer’s own address',
      'LogoutURI': 'Address to sign out at',
      'UserIdentifier': 'Field with the user name',
      'Scopes': 'Scopes',
    };
    return _settingsForm(
      context,
      system: system,
      title: 'OAuth',
      note: 'People sign in at another service. The app then signs in with an access token of the account',
      confirm: used ? null : 'Everyone but the first account signs in this way from now on',
      fields: [
        for (final k in texts.entries)
          FieldSpec(k.key, label: k.value, optional: const {'LogoutURI', 'Scopes'}.contains(k.key)),
        const FieldSpec('ClientSecret', label: 'Client secret', secret: true, help: 'The old one stays when empty'),
        const FieldSpec('SSO', label: 'Don’t ask again when already signed in there', kind: FieldKind.boolean),
        const FieldSpec('OAuthAutoCreateUsers', label: 'Make accounts for new people', kind: FieldKind.boolean),
        const FieldSpec('DefaultTeamID', label: 'Team for new people', format: 'team'),
        const FieldSpec(
          'AuthStyle',
          label: 'How the secret is sent',
          kind: FieldKind.choice,
          options: ['0', '1', '2'],
          optionLabels: {'0': 'Find out', '1': 'In the request', '2': 'In the header'},
        ),
      ],
      preset: {
        for (final k in texts.keys) k: o.str(k),
        'SSO': o.boolean('SSO', true),
        'OAuthAutoCreateUsers': o.boolean('OAuthAutoCreateUsers'),
        if (o.integer('DefaultTeamID') > 0) 'DefaultTeamID': '${o.integer('DefaultTeamID')}',
        'AuthStyle': '${o.integer('AuthStyle')}',
      },
      // Portainer replaces all of it, so what isn't shown goes along.
      body: (v) => {
        'AuthenticationMethod': 3,
        'OAuthSettings': {
          ...o.raw,
          for (final k in texts.keys) k: _t(v, k),
          if (_t(v, 'ClientSecret').isNotEmpty) 'ClientSecret': _t(v, 'ClientSecret'),
          'SSO': v['SSO'] == true,
          'OAuthAutoCreateUsers': v['OAuthAutoCreateUsers'] == true,
          'DefaultTeamID': int.tryParse(_t(v, 'DefaultTeamID')) ?? 0,
          'AuthStyle': int.tryParse(_t(v, 'AuthStyle')) ?? 0,
        },
      },
    );
  }
}

class _LdapForm extends ConsumerWidget {
  const _LdapForm({required this.system, required this.settings});

  final String system;
  final J settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = settings.obj('LDAPSettings'), tls = l.obj('TLSConfig');
    final used = settings.integer('AuthenticationMethod', 1) == 2;
    J first(List<J> all) => all.isEmpty ? const J({}) : all.first;
    final users = first(l.objs('SearchSettings')), groups = first(l.objs('GroupSearchSettings'));
    return FieldsFormScreen(
      system: system,
      title: 'LDAP or Active Directory',
      submit: 'Try and save',
      fields: const [
        FieldSpec('URL', label: 'Server', hint: 'ldap.example.com:389', optional: false),
        FieldSpec(
          'security',
          label: 'Encryption',
          kind: FieldKind.choice,
          options: ['none', 'start', 'tls'],
          optionLabels: {'none': 'None', 'start': 'StartTLS', 'tls': 'TLS, usually port 636'},
          optional: false,
        ),
        FieldSpec('skip', label: 'Skip the certificate check', kind: FieldKind.boolean),
        FieldSpec(
          'ca',
          label: 'CA certificate',
          multiline: true,
          hint: '-----BEGIN CERTIFICATE-----',
          help: 'Of a server with a certificate of its own. The old one stays when empty',
        ),
        FieldSpec('ReaderDN', label: 'Account that reads the directory', hint: 'cn=reader,dc=example,dc=com'),
        FieldSpec('Password', label: 'Its password', secret: true, help: 'The old one stays when empty'),
        FieldSpec('BaseDN', label: 'Where the people are', hint: 'ou=people,dc=example,dc=com', optional: false),
        FieldSpec('attribute', label: 'Field with the user name', hint: 'uid or sAMAccountName', optional: false),
        FieldSpec('filter', label: 'Only these people', hint: '(objectClass=person)'),
        FieldSpec('GroupBaseDN', label: 'Where the groups are', help: 'People join teams with the name of a group'),
        FieldSpec('groupAttribute', label: 'Field with the members', hint: 'member'),
        FieldSpec('groupFilter', label: 'Only these groups', hint: '(objectClass=groupOfNames)'),
        FieldSpec('auto', label: 'Make accounts for new people', kind: FieldKind.boolean),
      ],
      preset: {
        'URL': l.str('URL'),
        'security': tls.boolean('TLS')
            ? 'tls'
            : l.boolean('StartTLS')
            ? 'start'
            : 'none',
        'skip': tls.boolean('TLSSkipVerify'),
        'ReaderDN': l.str('ReaderDN'),
        'BaseDN': users.str('BaseDN'),
        'attribute': users.str('UserNameAttribute'),
        'filter': users.str('Filter'),
        'GroupBaseDN': groups.str('GroupBaseDN'),
        'groupAttribute': groups.str('GroupAttribute'),
        'groupFilter': groups.str('GroupFilter'),
        'auto': l.boolean('AutoCreateUsers', true),
      },
      plan: const FormPlan(note: 'Portainer tries the server before the settings are saved'),
      onSubmit: (context, v) async {
        final mode = _t(v, 'security');
        final url = _t(v, 'URL');
        final body = {
          ...l.raw,
          'URL': url.contains(':') ? url : '$url:${mode == 'tls' ? 636 : 389}',
          'AnonymousMode': _t(v, 'ReaderDN').isEmpty,
          'ReaderDN': _t(v, 'ReaderDN'),
          if (_t(v, 'Password').isNotEmpty) 'Password': _t(v, 'Password'),
          'StartTLS': mode == 'start',
          'TLSConfig': {...tls.raw, 'TLS': mode == 'tls', 'TLSSkipVerify': v['skip'] == true},
          'SearchSettings': [
            {'BaseDN': _t(v, 'BaseDN'), 'Filter': _t(v, 'filter'), 'UserNameAttribute': _t(v, 'attribute')},
            // Further places to look come from Portainer's own page.
            for (final o in l.objs('SearchSettings').skip(1)) o.raw,
          ],
          'GroupSearchSettings': [
            {
              'GroupBaseDN': _t(v, 'GroupBaseDN'),
              'GroupFilter': _t(v, 'groupFilter'),
              'GroupAttribute': _t(v, 'groupAttribute'),
            },
            for (final o in l.objs('GroupSearchSettings').skip(1)) o.raw,
          ],
          'AutoCreateUsers': v['auto'] == true,
        };
        try {
          final client = await ref.read(systemClientProvider(system).future);
          if (_t(v, 'ca').isNotEmpty) await sendTlsFile(client, 'ldap', 'ca', _t(v, 'ca'));
          await client.post('/ldap/check', body: {'LDAPSettings': body});
        } on SystemException catch (e) {
          if (context.mounted) showMessage(context, 'Portainer can’t use the server: ${e.message}');
          return false;
        }
        if (!context.mounted) return false;
        return runCall(
          context,
          system: system,
          verb: 'PUT',
          path: '/settings',
          values: {'AuthenticationMethod': 2, 'LDAPSettings': body},
          label: 'Save the LDAP settings',
          confirm: used ? null : 'Everyone but the first account signs in this way from now on',
          confirmLabel: 'Save',
          done: 'Saved',
        );
      },
    );
  }
}

/// Portainer's own certificate.
class CertificateSettings extends ConsumerWidget {
  const CertificateSettings({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/ssl');
    final pinned = ref.watch(systemProfileProvider(system))?.pinnedCertSha256 != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Certificate')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/ssl'),
        builder: (context, data) {
          final s = J.of(data);
          return ListView(
            padding: pagePadding,
            children: [
              FactsPanel([
                ('Kind', s.boolean('selfSigned') ? 'Self-signed: made by Portainer' : 'Your own'),
                ('Also without encryption', s.boolean('httpEnabled') ? 'Yes, over HTTP' : 'No, HTTPS only'),
              ]),
              const SizedBox(height: Space.x4),
              SwitchesPanel(
                rows: [
                  SwitchRow(
                    'Also answer over HTTP',
                    s.boolean('httpEnabled'),
                    (on) => runCall(
                      context,
                      system: system,
                      verb: 'PUT',
                      path: '/ssl',
                      values: {'httpEnabled': on},
                      label: on ? 'Answer over HTTP too' : 'Answer over HTTPS only',
                      confirm: on
                          ? 'Passwords sent that way can be read on the network'
                          : 'Whatever reaches Portainer over HTTP is locked out, agents and other programs too',
                      confirmLabel: on ? 'Allow' : 'Turn off',
                      destructive: true,
                      done: 'Portainer starts again with the change',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.x4),
              LinkPanel([
                LinkRow(
                  Ic.badgeCheck,
                  'Use your own certificate',
                  () => openPage<void>(
                    context,
                    FieldsFormScreen(
                      system: system,
                      title: 'Your own certificate',
                      submit: 'Use it',
                      fields: const [
                        FieldSpec('cert', label: 'Certificate, with its chain', multiline: true, optional: false),
                        FieldSpec('key', label: 'Its key', multiline: true, secret: true, optional: false),
                      ],
                      plan: FormPlan(
                        note: pinned
                            ? 'This app trusts only the present certificate. It asks you to look at the new one '
                                  'afterwards'
                            : null,
                      ),
                      onSubmit: (context, v) => runCall(
                        context,
                        system: system,
                        verb: 'PUT',
                        path: '/ssl',
                        values: {'cert': '${_t(v, 'cert')}\n', 'key': '${_t(v, 'key')}\n'},
                        label: 'Change the certificate',
                        confirm: 'Portainer starts again with it. With a wrong one it can’t be reached over HTTPS',
                        confirmLabel: 'Change',
                        destructive: true,
                        done: 'Portainer starts again with the new certificate',
                      ),
                    ),
                  ),
                ),
              ]),
            ],
          );
        },
      ),
    );
  }
}

/// Saves Portainer's own data to the phone.
class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context) => FieldsFormScreen(
    system: system,
    title: 'Back up Portainer',
    submit: 'Save to this phone',
    fields: const [
      FieldSpec('password', label: 'Password for the file', secret: true, help: 'Nobody can open it without'),
      FieldSpec('again', label: 'Once more', secret: true),
    ],
    plan: const FormPlan(
      note:
          'The file has every setting, login and key that Portainer holds, but no containers and no volumes. Keep it '
          'somewhere safe. It is put back when a new Portainer starts for the first time',
    ),
    onSubmit: (context, v) async {
      final password = _t(v, 'password');
      if (password != _t(v, 'again')) {
        showMessage(context, 'The passwords aren’t the same');
        return false;
      }
      if (password.isEmpty &&
          !await confirmAction(
            context,
            title: 'Without a password?',
            message: 'Whoever gets the file gets into every environment',
            confirmLabel: 'Save without',
            destructive: true,
          )) {
        return false;
      }
      if (!context.mounted) return false;
      final day = DateTime.now().toIso8601String().substring(0, 10);
      await downloadTo(
        context,
        system: system,
        method: 'POST',
        path: '/backup',
        body: {'password': password},
        name: 'portainer-backup-$day.tar.gz${password.isEmpty ? '' : '.encrypted'}',
      );
      return true;
    },
  );
}

/// Which Portainer this is, and what it has inside.
class VersionScreen extends ConsumerWidget {
  const VersionScreen({super.key, required this.system});

  final String system;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = watchGet(ref, system, '/system/version');
    final status = J.of(watchGet(ref, system, '/system/status').value);
    final info = J.of(watchGet(ref, system, '/system/info').value);
    final nodes = J.of(watchGet(ref, system, '/system/nodes').value).integer('nodes');
    return Scaffold(
      appBar: AppBar(title: const Text('Version')),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, '/system/version'),
        builder: (context, data) {
          final v = J.of(data), d = v.obj('Dependencies'), b = v.obj('Build');
          return ListView(
            padding: pagePadding,
            children: [
              if (v.boolean('UpdateAvailable'))
                InlineNotice('Portainer ${v.str('LatestVersion')} is out', tone: NoticeTone.info),
              FactsPanel(
                [
                  ('Version', v.str('ServerVersion', status.str('Version'))),
                  ('Edition', v.str('ServerEdition') == 'CE' ? 'Community' : v.str('ServerEdition')),
                  ('Support', v.str('VersionSupport') == 'LTS' ? 'Long-term' : v.str('VersionSupport')),
                  ('Runs on', info.str('platform')),
                  if (nodes > 0) ('Machines', '$nodes'),
                  ('Database', v.str('DatabaseVersion')),
                  ('Instance', status.str('InstanceID')),
                ],
                mono: const {'Instance'},
              ),
              const PageHeader('Inside it'),
              FactsPanel([
                ('Docker', d.str('DockerVersion')),
                ('Compose', d.str('ComposeVersion')),
                ('Helm', d.str('HelmVersion')),
                ('kubectl', d.str('KubectlVersion')),
                ('Go', b.str('GoVersion')),
                ('Build', dots([b.str('BuildNumber'), b.str('GitCommit')])),
              ]),
              const PageHeader('Only in the Business Edition'),
              Text(businessOnly, style: context.text.bodySmall),
            ],
          );
        },
      ),
    );
  }
}

/// What Portainer keeps for its paid edition, so nobody looks for it here.
const businessOnly =
    'Roles beside administrator and user, activity logs, backup to S3, notifications, licences, container image '
    'status, alerts, edge configurations and the waiting room, provisioning of clusters in the cloud, registry '
    'browsing, and quotas for storage and load balancers.';
