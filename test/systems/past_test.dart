import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/util/format.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/systems/pbs/pbs_home.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/proxmox/tasks/past.dart';
import 'package:komodo_hub/systems/proxmox/tasks/task_screen.dart';
import 'package:komodo_hub/systems/pve/cluster_screen.dart';
import 'package:komodo_hub/systems/pve/join_shell.dart';
import 'package:komodo_hub/systems/pve/pve_home.dart';
import 'package:komodo_hub/ui/terminal/live_terminal.dart';
import 'package:komodo_hub/ui/theme/theme.dart';
import 'package:komodo_hub/ui/widgets/status.dart';

import '../support/fake_system.dart';
import '../support/harness.dart';
import '../support/systems_showcase.dart';

const _codeAsked =
    'TFA-enabled login currently works only with a TTY. at /usr/share/perl5/PVE/APIClient/LWP.pm line 121';
final _threeDays = DateTime.now().subtract(const Duration(days: 3, hours: 2)).millisecondsSinceEpoch ~/ 1000;

PxTask _task(String type, String id, int start, {String status = 'OK', String node = 'atlas'}) => PxTask(
  J({'type': type, 'id': id, 'node': node, 'starttime': start, 'endtime': start + 5, 'status': status, 'upid': ''}),
);

String _upid(String type, String id, int start, {String node = 'atlas'}) =>
    'UPID:$node:0000A1B2:00C3D4E5:${start.toRadixString(16).toUpperCase()}:$type:$id:root@pam:';

const _alone = [
  {'type': 'node', 'name': 'atlas', 'online': 1, 'local': 1, 'ip': '10.0.0.11'},
];
const _joined = [
  {'type': 'cluster', 'name': 'rack', 'quorate': 1, 'nodes': 4, 'version': 4},
  ..._alone,
];

FakeProxmox _pve(Map<String, Object?> more) => FakeProxmox(ProxmoxProduct.pve, {...pveAnswers, ...more});

Map<String, Object?> _failedJoin(List<Object> cluster, {List<Object> resources = const []}) => {
  '/cluster/status': cluster,
  '/cluster/resources': resources,
  '*status': {'status': 'stopped', 'exitstatus': _codeAsked, 'starttime': _threeDays},
  '*log': [
    {'n': 1, 't': "Establishing API connection with host '192.168.1.10'"},
    {'n': 2, 't': 'TASK ERROR: $_codeAsked'},
  ],
};

void main() {
  setUpAll(loadFonts);

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Tone toneAt(WidgetTester tester, String words) =>
      tester.widget<StatusLabel>(find.widgetWithText(StatusLabel, words)).tone!;

  test('an age is said in whole words', () {
    final now = DateTime(2027, 1, 1, 12);
    String ago(Duration d) => Fmt.agoWords(now.subtract(d).millisecondsSinceEpoch, now: now);
    expect(ago(const Duration(seconds: 10)), 'just now');
    expect(ago(const Duration(seconds: 50)), '1 minute ago');
    expect(ago(const Duration(hours: 1)), '1 hour ago');
    expect(ago(const Duration(days: 3, hours: 5)), '3 days ago');
    expect(ago(const Duration(days: 20)), '2 weeks ago');
    expect(ago(const Duration(days: 90)), '3 months ago');
    expect(ago(const Duration(days: 800)), '2 years ago');
    // A server whose clock is ahead.
    expect(ago(const Duration(minutes: -3)), 'just now');
  });

  group('a failure is only settled when the server shows it', () {
    String? settled(PxTask t, {List<PxTask> tasks = const [], List<J> cluster = const [], List<J> guests = const []}) =>
        settledBy(t, worked: Worked(tasks), cluster: cluster, guests: guests);

    test('a join, by the node being in a cluster now', () {
      final t = _task('clusterjoin', '', 100, status: _codeAsked);
      expect(settled(t), isNull);
      expect(settled(t, cluster: jList(_alone)), isNull);
      expect(settled(t, cluster: jList(_joined)), 'atlas is in the cluster rack now');
      // Another node than the one that failed.
      expect(
        settled(
          _task('clusterjoin', '', 100, status: 'x', node: 'zeus'),
          cluster: jList(_joined),
        ),
        isNull,
      );
    });

    test('a step, by the same step working later', () {
      final t = _task('aptupdate', '', 100, status: 'no network');
      expect(settled(t, tasks: [_task('aptupdate', '', 200)]), startsWith('The same step worked'));
      expect(settled(t, tasks: [_task('aptupdate', '', 50)]), isNull);
      expect(settled(t, tasks: [_task('aptupdate', '', 200, node: 'borg')]), isNull);
      expect(settled(t, tasks: [_task('aptupdate', '', 200, status: 'no network')]), isNull);
      final gc = _task('garbage_collection', 'main', 100, status: 'x');
      expect(settled(gc, tasks: [_task('garbage_collection', 'other', 200)]), isNull);
      expect(settled(gc, tasks: [_task('garbage_collection', 'main', 200)]), isNotNull);
    });

    test('not where a later success may be about something else', () {
      for (final type in ['vzdump', 'qmconfig', 'qmsnapshot', 'verificationjob', 'imgcopy']) {
        expect(
          settled(_task(type, '100', 100, status: 'x'), tasks: [_task(type, '100', 200)]),
          isNull,
          reason: type,
        );
      }
      // No name, so nothing says that it is the same.
      expect(settled(_task('download', '', 100, status: 'x'), tasks: [_task('download', '', 200)]), isNull);
    });

    test('a guest, by how it is now, on whichever node', () {
      final t = _task('qmstart', '100', 100, status: 'timeout');
      final on = jList([
        {'type': 'qemu', 'vmid': 100, 'status': 'running', 'node': 'borg'},
      ]);
      expect(settled(t, guests: on), 'It is running now');
      expect(settled(_task('qmshutdown', '100', 100, status: 'timeout'), guests: on), isNull);
      expect(settled(t, tasks: [_task('qmstart', '100', 200, node: 'borg')]), isNotNull);
    });

    test('never one that worked, runs or ended without a word', () {
      final later = [_task('aptupdate', '', 200)];
      expect(settled(_task('aptupdate', '', 100), tasks: later), isNull);
      expect(settled(_task('aptupdate', '', 100, status: ''), tasks: later), isNull);
      expect(_task('aptupdate', '', 100, status: '').failed, isFalse);
    });
  });

  group('the command that joins', () {
    final print = List.filled(32, 'ab').join(':');

    test('has the address, the links that were set and the certificate', () {
      expect(joinCommand(host: '192.168.1.10'), 'pvecm add 192.168.1.10');
      expect(
        joinCommand(host: 'pve-1.lan', links: {1: 'fd00::11', 0: '10.0.0.11', 2: ''}, fingerprint: print),
        'pvecm add pve-1.lan --link0 10.0.0.11 --link1 fd00::11 --fingerprint ${print.toUpperCase()}',
      );
    });

    test('is refused when a part of it could be anything else', () {
      for (final bad in [
        '',
        '-force',
        '--use_ssh',
        '10.0.0.1; reboot',
        '10.0.0.1\nreboot',
        '10.0.0.1\n',
        '10.0.0.1\r',
        r'$(reboot)',
        '`reboot`',
        'a b',
        'a|b',
        'a&b',
        'host/..',
        '10.0.0.300',
        '10.0.0',
        'fe80::1%eth0;id',
        'fd00::zz',
        'höst',
        'a..b',
        'a-',
        "x'y",
      ]) {
        expect(isHost(bad), isFalse, reason: bad);
        expect(joinCommand(host: bad), isNull, reason: bad);
        expect(
          joinCommand(host: '10.0.0.1', links: {0: bad}),
          bad.isEmpty ? isNotNull : isNull,
          reason: bad,
        );
      }
      expect(joinCommand(host: '10.0.0.1', fingerprint: '$print; id'), isNull);
      expect(joinCommand(host: '10.0.0.1', fingerprint: 'AB:CD'), isNull);
      expect(joinCommand(host: '10.0.0.1', links: {8: '10.0.0.2'}), isNull);
    });

    test('takes the other node from the log, if it is an address', () {
      expect(joinedHost(["Establishing API connection with host '192.168.1.10'", 'x']), '192.168.1.10');
      expect(joinedHost(["Establishing API connection with host 'a;reboot'"]), '');
      expect(joinedHost(const []), '');
    });
  });

  for (final dark in [false, true]) {
    testWidgets('an old join of a node that is in a cluster is in the past, dark: $dark', (tester) async {
      final client = _pve(_failedJoin(_joined));
      await pumpSystem(tester, TaskScreen(system: 'sys', upid: _upid('clusterjoin', '', _threeDays)), {
        'sys': client,
      }, dark: dark);
      expect(toneAt(tester, 'Failed 3 days ago'), Tone.idle);
      expect(find.textContaining('atlas is in the cluster rack now, so this error is in the past'), findsOneWidget);
      expect(find.text(_codeAsked), findsOneWidget);
      expect(find.text('Join in the shell'), findsNothing);
      final danger = (dark ? Palette.dark : Palette.light).tones.danger;
      expect(tester.widgetList<Text>(find.byType(Text)).where((t) => t.style?.color == danger), isEmpty);
      await leave(tester);
    });
  }

  testWidgets('a join that still matters stays red, says why, and leads to the shell', (tester) async {
    final client = _pve(_failedJoin(_alone));
    await pumpSystem(tester, TaskScreen(system: 'sys', upid: _upid('clusterjoin', '', _threeDays)), {'sys': client});
    expect(toneAt(tester, 'Failed 3 days ago'), Tone.danger);
    expect(find.text(_codeAsked), findsOneWidget);
    expect(find.textContaining('only in a shell'), findsOneWidget);
    await tester.tap(find.text('Join in the shell'));
    await settle(tester, frames: 20);
    expect(find.text('pvecm add 192.168.1.10'), findsOneWidget);

    // An address that isn't one gives no command.
    final link = find.widgetWithText(TextFormField, 'Address of this node on link 0');
    await tester.enterText(link, '10.0.0.11; reboot');
    await settle(tester);
    expect(find.text('Fill in the addresses first'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Open the shell')).onPressed, isNull);
    await tester.enterText(link, '10.0.0.11');
    await settle(tester);
    expect(find.text('pvecm add 192.168.1.10 --link0 10.0.0.11'), findsOneWidget);

    // As strong a question as before the usual join.
    await tester.tap(find.widgetWithText(FilledButton, 'Open the shell'));
    await settle(tester, frames: 20);
    expect(find.text(joinWarning), findsOneWidget);
    final go = find.widgetWithText(FilledButton, 'Open the shell').last;
    expect(tester.widget<FilledButton>(go).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'atlas');
    await tester.pump();
    client.results['POST /nodes/atlas/termproxy'] = {'port': 5900, 'ticket': 'T'};
    await tester.tap(go);
    await settle(tester, frames: 20);
    expect(find.byType(LiveTerminalScreen), findsOneWidget);
    expect(client.sent.map((s) => '${s.verb} ${s.path}'), ['POST /nodes/atlas/termproxy']);
    await leave(tester);
  });

  testWidgets('a node with guests is told that Proxmox refuses it', (tester) async {
    final guests = [
      {'type': 'qemu', 'vmid': 100, 'node': 'atlas', 'status': 'stopped'},
      {'type': 'lxc', 'vmid': 101, 'node': 'atlas', 'status': 'running'},
    ];
    final client = _pve(_failedJoin(_alone, resources: guests));
    await pumpSystem(tester, TaskScreen(system: 'sys', upid: _upid('clusterjoin', '', _threeDays)), {'sys': client});
    expect(find.textContaining('Proxmox refuses this join: atlas has 2 guests'), findsOneWidget);
    await leave(tester);
    await pumpSystem(tester, const JoinClusterScreen(system: 'sys'), {'sys': client});
    expect(find.textContaining('Proxmox refuses this join: atlas has 2 guests'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the join page offers the shell, with what the join information says', (tester) async {
    final print = List.filled(32, 'AB').join(':');
    final text = joinInformation(
      J({
        'preferred_node': 'zeus',
        'nodelist': [
          {
            'name': 'zeus',
            'pve_addr': '10.0.0.10',
            'pve_fp': print,
            'ring0_addr': '10.0.0.10',
            'ring1_addr': '10.1.0.10',
          },
        ],
        'totem': {'cluster_name': 'rack'},
      }),
    );
    await pumpSystem(tester, const JoinClusterScreen(system: 'sys'), {'sys': _pve(_failedJoin(_alone))});
    await tester.enterText(find.byType(TextFormField), text);
    await settle(tester);
    await tester.ensureVisible(find.text('Join in the shell'));
    await tester.tap(find.text('Join in the shell'));
    await settle(tester, frames: 20);
    expect(find.text('Address of this node on link 1'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('pvecm add'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('pvecm add 10.0.0.10 --fingerprint $print'), findsOneWidget);
    await leave(tester);

    // A node that is in one already can't go on.
    await pumpSystem(tester, const JoinClusterScreen(system: 'sys'), {'sys': _pve(_failedJoin(_joined))});
    await tester.enterText(find.byType(TextFormField), text);
    await settle(tester);
    expect(find.text('atlas is in the cluster rack already'), findsOneWidget);
    expect(find.text('Join in the shell'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNull);
    await leave(tester);
  });

  testWidgets('a ready command goes in without Enter, and only when asked', (tester) async {
    final pipe = _Pipe();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Palette.light),
        home: LiveTerminalScreen(
          title: 'atlas',
          subtitle: 'Shell',
          connect: () async => pipe,
          ready: const ReadyCommand('pvecm add 10.0.0.10', before: 'Before', after: 'After'),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(pipe.typed, isEmpty);
    await tester.tap(find.text('Put it in'));
    await tester.pump();
    expect(pipe.typed, ['pvecm add 10.0.0.10']);
    expect(find.text('After'), findsOneWidget);
    expect(find.text('Put it in'), findsNothing);
    expect(const ReadyCommand('a\r', before: '', after: '').isSafe, isFalse);
    await leave(tester);
  });

  testWidgets('home and task lists tell an old failure from one that matters', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Map<String, Object> row(String type, String id, int start, String status) => {
      'upid': _upid(type, id, start),
      'type': type,
      'id': id,
      'node': 'atlas',
      'user': 'root@pam',
      'starttime': start,
      'endtime': start,
      'status': status,
    };
    final rows = [
      row('aptupdate', '', now - 3600, 'OK'),
      row('imgcopy', '', now - 2 * 3600, 'disk full'),
      row('aptupdate', '', now - 2 * 86400, 'no network'),
      row('clusterjoin', '', now - 4 * 86400, _codeAsked),
    ];
    final client = _pve({'/cluster/tasks': rows, '/cluster/status': _joined, '/nodes/atlas/tasks': rows});
    for (final page in [
      const PveHome(system: 'sys'),
      const TaskListScreen(system: 'sys', path: '/nodes/atlas/tasks'),
    ]) {
      await pumpSystem(tester, page, {'sys': client}, size: const Size(412, 2400));
      expect(toneAt(tester, 'Failed 2 hours ago'), Tone.danger);
      expect(find.text('disk full'), findsOneWidget);
      expect(toneAt(tester, 'Failed 2 days ago'), Tone.idle);
      expect(find.text('The same step worked 1 hour ago'), findsOneWidget);
      expect(toneAt(tester, 'Failed 4 days ago'), Tone.idle);
      expect(find.text('atlas is in the cluster rack now'), findsOneWidget);
      await leave(tester);
    }
  });

  testWidgets('Backup Server counts what worked later apart', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Map<String, Object> row(String id, int start, String status) => {
      'upid': 'UPID:vault:0000A1B2:00C3D4E5:00000001:${start.toRadixString(16)}:garbage_collection:$id:root@pam:',
      'worker_type': 'garbage_collection',
      'worker_id': id,
      'node': 'vault',
      'user': 'root@pam',
      'starttime': start,
      'endtime': start,
      'status': status,
    };
    final client = FakeProxmox(ProxmoxProduct.pbs, {
      ...pbsAnswers,
      '/nodes/localhost/tasks': [
        row('main', now - 3600, 'OK'),
        row('offsite', now - 7200, 'no space'),
        row('main', now - 10800, 'no space'),
      ],
    });
    await pumpSystem(tester, const PbsHome(system: 'sys'), {'sys': client}, size: const Size(412, 3000));
    expect(toneAt(tester, '1 failed'), Tone.danger);
    expect(toneAt(tester, '1 failed, worked later'), Tone.idle);
    await leave(tester);
  });

  testWidgets('without an answer about the cluster a failed join stays red', (tester) async {
    final client = _pve({..._failedJoin(_alone), '/cluster/status': const NetworkException('down')});
    await pumpSystem(tester, TaskScreen(system: 'sys', upid: _upid('clusterjoin', '', _threeDays)), {'sys': client});
    expect(toneAt(tester, 'Failed 3 days ago'), Tone.danger);
    expect(find.text('Join in the shell'), findsNothing);
    await leave(tester);
  });

  testWidgets('a very long error scrolls and leaves room for the log', (tester) async {
    final client = _pve({
      '*status': {'status': 'stopped', 'exitstatus': 'word ' * 2000, 'starttime': _threeDays},
      '*log': [
        {'n': 1, 't': 'the log'},
      ],
    });
    await pumpSystem(tester, TaskScreen(system: 'sys', upid: _upid('imgcopy', '', _threeDays)), {'sys': client});
    expect(tester.takeException(), isNull);
    expect(find.text('the log'), findsOneWidget);
    await leave(tester);
  });
}

class _Pipe implements TerminalPipe {
  final typed = <String>[];

  @override
  Stream<List<int>> get output => Stream.fromFuture(Completer<List<int>>().future);

  @override
  void input(String text) => typed.add(text);

  @override
  void resize(int cols, int rows) {}

  @override
  Future<void> close() async {}
}
