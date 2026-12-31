import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/systems/areas/area.dart';
import 'package:komodo_hub/systems/areas/area_screens.dart';
import 'package:komodo_hub/systems/forms/field_spec.dart';
import 'package:komodo_hub/systems/forms/fields_form_screen.dart';
import 'package:komodo_hub/systems/pdm/figures.dart';
import 'package:komodo_hub/systems/portainer/containers.dart';
import 'package:komodo_hub/systems/portainer/models.dart' show Box, Env;
import 'package:komodo_hub/systems/proxmox/more_pages.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/pve/datacenter_areas.dart';
import 'package:komodo_hub/systems/pve/guest_screen.dart';
import 'package:komodo_hub/systems/pve/models.dart';
import 'package:komodo_hub/systems/registry.dart';
import 'package:komodo_hub/systems/state/system_api.dart';
import 'package:komodo_hub/systems/ui/browser_sign_in.dart';
import 'package:komodo_hub/systems/ui/connection_tile.dart';
import 'package:komodo_hub/systems/ui/control_center_screen.dart';
import 'package:komodo_hub/systems/ui/json_screen.dart';

import '../support/fake_system.dart';
import '../support/harness.dart';
import '../support/systems_showcase.dart';

/// Renders the first screens of every other system in both themes against
/// sample servers. With SCREENSHOTS=1 it also writes PNGs to test/goldens.
void main() {
  final screenshots = Platform.environment['SCREENSHOTS'] == '1';
  setUpAll(loadFonts);

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Future<void> picture(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    if (screenshots) await expectLater(find.byType(MaterialApp), matchesGoldenFile('../goldens/$name.png'));
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('control center, $theme', (tester) async {
      final clients = {
        for (final (type, name) in [
          ('pve', 'Rack'),
          ('pbs', 'Vault'),
          ('pdm', 'All sites'),
          ('portainer', 'Containers'),
        ])
          type: showcaseClient(type, name: name),
      };
      await pumpSystem(tester, const ControlCenterScreen(), clients, dark: dark);
      expect(find.text('Rack'), findsWidgets);
      await picture(tester, 'control_center_$theme');
      await tester.scrollUntilVisible(find.text('Containers'), 200, scrollable: find.byType(Scrollable).first);
      await settle(tester);
      await picture(tester, 'control_center_more_$theme');
      await leave(tester);
    });

    for (final (type, tabs) in [
      ('pve', ['Guests', 'Storage']),
      ('pbs', <String>[]),
      ('pdm', <String>[]),
      ('portainer', <String>[]),
    ]) {
      testWidgets('$type, $theme', (tester) async {
        final client = showcaseClient(
          type,
          id: 'sys',
          name: const {'pve': 'Rack', 'pbs': 'Vault', 'pdm': 'All sites', 'portainer': 'Containers'}[type]!,
        );
        await pumpSystem(tester, systemType(type)!.home('sys'), {'sys': client}, dark: dark);
        await picture(tester, '${type}_home_$theme');
        expect((client as FakeAnswers).missing.where((p) => !p.startsWith('/access')), isEmpty);
        for (final t in tabs) {
          await tester.tap(find.ancestor(of: find.textContaining(t), matching: find.byType(Tab)));
          await settle(tester);
          await picture(tester, '${type}_${t.toLowerCase()}_$theme');
        }
        await leave(tester);
      });
    }

    testWidgets('a virtual machine, $theme', (tester) async {
      final rows = ClusterResources(pveAnswers['/cluster/resources']).guests;
      final guest = rows.firstWhere((g) => g.vmid == 102);
      await pumpSystem(tester, GuestScreen(system: 'sys', vmid: 102, first: guest), {
        'sys': showcaseClient('pve', id: 'sys'),
      }, dark: dark);
      expect(find.textContaining('Running'), findsWidgets);
      await picture(tester, 'pve_guest_$theme');
      await leave(tester);
    });

    for (final (name, environment) in [('docker', 'compose-host'), ('kube', 'cluster')]) {
      testWidgets('an environment, $name, $theme', (tester) async {
        await pumpSystem(tester, systemType('portainer')!.home('sys'), {
          'sys': showcaseClient('portainer', id: 'sys'),
        }, dark: dark);
        await tester.tap(find.text(environment));
        await settle(tester, frames: 20);
        await picture(tester, 'portainer_${name}_$theme');
        await tester.tap(find.widgetWithText(Tab, name == 'kube' ? 'Apps' : 'Stacks'));
        await settle(tester);
        await picture(tester, 'portainer_${name}_list_$theme');
        await leave(tester);
      });
    }
  }

  testWidgets('a question names the server, and nothing runs before the name is typed', (tester) async {
    final client = showcaseClient('pve', id: 'sys', name: 'Attic');
    var done = 0;
    await pumpSystem(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final ok = await runCall(
                context,
                system: 'sys',
                verb: 'DELETE',
                path: '/nodes/atlas/qemu/102',
                label: 'Remove media',
                confirm: 'Its disks are lost',
                confirmLabel: 'Remove',
                destructive: true,
                typeToConfirm: 'media',
              );
              if (ok) done++;
            },
            child: const Text('go'),
          ),
        ),
      ),
      {'sys': client},
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    expect(find.text('On Attic (Proxmox VE)'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect((client as FakeAnswers).sent, isEmpty);
    await tester.enterText(find.byType(TextField), 'media');
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(client.sent.single.path, '/nodes/atlas/qemu/102');
    await settle(tester, frames: 30);
    expect(done, 1);
    await leave(tester);
  });

  testWidgets('a trusted certificate can be forgotten', (tester) async {
    final client = showcaseClient('pve', id: 'sys', name: 'Attic');
    var answer = false;
    await pumpSystem(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await confirmForgetPin(context, 'Attic', 'ab' * 32),
            child: const Text('go'),
          ),
        ),
      ),
      {'sys': client},
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    expect(find.textContaining(List.filled(32, 'AB').join(':')), findsOneWidget);
    await tester.tap(find.text('Forget certificate'));
    await settle(tester);
    expect(answer, isTrue);
    await leave(tester);
  });

  testWidgets('volumes without a name stay unless the person says otherwise', (tester) async {
    final env = Env(const J({'Id': 1, 'Type': 1, 'Name': 'local'}));
    final box = Box(
      J({
        'Id': 'abc',
        'Names': ['/db'],
        'State': 'exited',
        'Mounts': [
          {'Type': 'volume', 'Name': 'f' * 64},
        ],
      }),
    );
    for (final (choice, removes) in [('keep the data', false), ('with the data', true)]) {
      final client = showcaseClient('portainer', id: 'sys');
      await pumpSystem(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => runBoxStep(context, 'sys', env, BoxStep.remove, [box]),
              child: const Text('go'),
            ),
          ),
        ),
        {'sys': client},
      );
      await tester.tap(find.text('go'));
      await settle(tester);
      await tester.tap(find.textContaining(choice));
      await settle(tester);
      expect(find.textContaining(removes ? 'are removed too' : 'are kept'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect((client as FakeAnswers).sent.single.query['v'], removes);
      await leave(tester);
    }
  });

  testWidgets('a secret in a form or an answer shows only after a press', (tester) async {
    await pumpSystem(
      tester,
      FieldsFormScreen(
        system: 'sys',
        title: 'Edit',
        fields: const [FieldSpec('env', label: 'Variables', multiline: true, secret: true)],
        preset: const {'env': 'DB_PASS=hush'},
        onSubmit: (_, _) async => false,
      ),
      {'sys': showcaseClient('portainer', id: 'sys')},
    );
    expect(find.textContaining('hush', findRichText: true), findsNothing);
    expect(find.textContaining('DB_PASS'), findsOneWidget);
    expect(find.text('No changes'), findsOneWidget);
    await tester.tap(find.text('Show and edit'));
    await settle(tester);
    expect(find.text('DB_PASS=hush'), findsOneWidget);
    await leave(tester);

    final client = FakePortainer(const {
      '/x': {
        'Env': ['DB_PASS=hush'],
      },
    });
    await pumpSystem(tester, const JsonScreen(system: 'sys', title: 'Inspect', path: '/x'), {'sys': client});
    expect(find.textContaining('hush'), findsNothing);
    await tester.tap(find.byTooltip('Show secrets'));
    await settle(tester);
    expect(find.textContaining('hush'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an outside login says what is wrong and can start again', (tester) async {
    var tries = 0;
    await pumpSystem(
      tester,
      BrowserSignInScreen(
        name: 'Rack',
        start: (back) async {
          tries++;
          throw const ServerException('no such realm', status: 500, product: 'Proxmox VE');
        },
      ),
      const {},
    );
    expect(find.textContaining('no such realm'), findsOneWidget);
    await tester.tap(find.text('Start again'));
    await settle(tester);
    expect(tries, 2);
    await leave(tester);
  });

  test('vault and settings hold no secret of a sample server', () async {
    final store = MemoryKeyValueStore();
    await Vault(store).upsertSystem(showcaseClient('pve').profile);
    expect(J.of(null).raw, isEmpty);
    expect(await store.read('systems.v1'), isNot(contains('ticket')));
  });

  testWidgets('a step on a thing knows every part of its address', (tester) async {
    final client = FakeProxmox(ProxmoxProduct.pve, {
      '/cluster/sdn/ipams/pve/status': [
        {'ip': '10.4.0.7', 'mac': 'BC:24:11:00:00:07', 'vnet': 'lan', 'zone': 'home', 'hostname': 'printer'},
      ],
    }, profile: fakeSystem('pve', id: 'sys'));
    final leases = sdnGroup.whereType<Area>().firstWhere((a) => a.title == 'Address leases');
    await pumpSystem(tester, AreaListScreen(system: 'sys', area: leases), {'sys': client});
    await tester.tap(find.text('10.4.0.7'));
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    await tester.tap(find.text('Remove').last);
    await settle(tester);
    expect(client.sent.single.path, '/cluster/sdn/vnets/lan/ips');
    await leave(tester);
  });

  testWidgets('an authenticator is added with a key made here', (tester) async {
    final client = FakeProxmox(ProxmoxProduct.pve, const {}, profile: fakeSystem('pve', id: 'sys'));
    await pumpSystem(tester, const AddAuthenticatorScreen(system: 'sys', user: 'cj@pam'), {'sys': client});
    await picture(tester, 'authenticator_light');
    final key = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((t) => RegExp(r'^([A-Z2-7]{4} ){7}[A-Z2-7]{4}$').hasMatch(t))
        .replaceAll(' ', '');
    for (final (i, text) in ['My phone', '123 456', 'hush'].indexed) {
      await tester.enterText(find.byType(TextField).at(i), text);
    }
    await settle(tester);
    await tester.tap(find.text('Turn it on'));
    await settle(tester);
    final sent = client.sent.single;
    expect(sent.path, '/access/tfa/cj%40pam');
    final body = J.of(sent.body);
    expect(body.str('totp'), contains('secret=$key&'));
    expect(body.str('value'), '123456');
    await leave(tester);
  });

  testWidgets('what a manager counted reads well', (tester) async {
    final client = FakeProxmox(ProxmoxProduct.pdm, {
      '/remotes/tasks/statistics': {
        'by-remote': {
          'home': {'ok': 40, 'error': 2, 'warning': 1},
          'office': {'ok': 12},
        },
        'by-type': {
          'vzdump': {'ok': 30, 'error': 2},
          'qmstart': {'ok': 22, 'warning': 1},
        },
      },
      '/resources/top-entities': {
        'guest-cpu': [
          for (final (i, n) in ['wiki', 'media', 'mail'].indexed)
            {
              'remote': 'home',
              'resource': {'name': n, 'node': 'atlas', 'type': 'pve-qemu'},
              'rrd-data': {
                'start': 1800000000,
                'resolution': 60,
                'data': [null, for (var k = 0; k < 60; k++) .1 + i * .2 + (k % 7) / 40],
              },
            },
        ],
      },
    }, profile: fakeSystem('pdm', id: 'sys'));
    await pumpSystem(tester, const TaskCountsScreen(system: 'sys'), {'sys': client});
    expect(find.textContaining('2 failed'), findsNWidgets(2));
    await picture(tester, 'pdm_counts_light');
    await leave(tester);
    await pumpSystem(tester, const BusiestScreen(system: 'sys'), {'sys': client});
    final mail = tester.getTopLeft(find.text('mail').last).dy, wiki = tester.getTopLeft(find.text('wiki').last).dy;
    expect(mail, lessThan(wiki));
    await picture(tester, 'pdm_busiest_light');
    await leave(tester);
  });

  testWidgets('pages of the host read what a server says', (tester) async {
    final client = FakeProxmox(ProxmoxProduct.pve, {
      '/nodes': [
        {'node': 'atlas'},
      ],
      '/nodes/atlas/apt/update-changelogs': [
        {
          'source': 'pve-manager',
          'entries': [
            {'version': '9.1.3', 'date': 'Mon, 21 Dec 2026', 'changes': '  * fix the clock'},
          ],
        },
      ],
      '/nodes/atlas/access-log/stats': {
        'total': {'requests': 900, 'client-errors': 4},
        'auth-ids': {
          'rows': [
            {'key': 'root@pam', 'requests': 880, 'client-errors': 4},
          ],
        },
      },
      '/nodes/atlas/sdn/zones/lab/ip-vrf': [
        {
          'ip': '10.4.0.0/24',
          'nexthops': ['10.0.0.12'],
          'protocol': 'bgp',
          'metric': 20,
        },
      ],
    }, profile: fakeSystem('pve', id: 'sys'));
    await pumpSystem(
      tester,
      const ChangelogsScreen(system: 'sys', path: '/nodes/atlas/apt/update-changelogs', title: 'Changes'),
      {'sys': client},
    );
    expect(find.textContaining('fix the clock'), findsOneWidget);
    await leave(tester);
    await pumpSystem(tester, const AccessStatsScreen(system: 'sys', node: 'atlas'), {'sys': client});
    expect(find.text('880'), findsOneWidget);
    await leave(tester);
    await pumpSystem(tester, zoneState('zone').page('sys', const {'zone': 'lab'}), {'sys': client});
    expect(find.text('10.4.0.0/24'), findsOneWidget);
    expect(find.textContaining('metric 20'), findsOneWidget);
    await picture(tester, 'pve_zone_light');
    await leave(tester);
  });
}
