import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/ui/drawings/containers.dart';
import 'package:komodo_hub/ui/drawings/drawing.dart';
import 'package:komodo_hub/ui/drawings/drives.dart';
import 'package:komodo_hub/ui/drawings/machines.dart';
import 'package:komodo_hub/ui/drawings/servers.dart';
import 'package:komodo_hub/ui/drawings/stores.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import '../support/harness.dart';

List<ServerFigures> _servers(int n, {int? lost}) => [
  for (var i = 0; i < n; i++)
    ServerFigures(
      name: 'node-${i + 1}',
      link: i == lost ? Link.lost : Link.ok,
      cpu: (i * 23 + 9) % 100,
      memory: (i * 37 + 20) % 100,
      disk: (i * 41 + 12) % 100,
    ),
];

List<Unit> _units(int n, Look look) => [for (var i = 0; i < n; i++) Unit('service-$i', look)];

final _all = <String, Drawing>{
  'rack_1': RackDrawing(_servers(1)),
  'rack_11': RackDrawing(_servers(11, lost: 3)),
  'rack_14': RackDrawing(_servers(14)),
  for (final link in Link.values)
    'server_${link.name}': ServerDrawing(
      ServerFigures(name: 'atlas', link: link, cpu: 48, memory: 36, disks: const [54, 21, 92, 78], traffic: true),
    ),
  'server_full': const ServerDrawing(
    ServerFigures(name: 'atlas', cpu: 100, memory: 100, disks: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]),
  ),
  'stack_mixed': StackDrawing('immich', const [
    Unit('server', Look.busy),
    Unit('machine-learning', Look.unhealthy),
    Unit('redis', Look.down),
    Unit('postgres', Look.lost),
    Unit('proxy', Look.stopped),
    Unit('backup', Look.running),
  ]),
  for (final look in Look.values) ...{
    'stack_${look.name}': StackDrawing('stack', _units(3, look)),
    'deployment_${look.name}': DeploymentDrawing(
      name: 'vaultwarden',
      look: look,
      cpu: 18,
      memory: 42,
      ports: 2,
      volumes: 2,
    ),
    'glyph_${look.name}': ContainerGlyph(look),
  },
  'drives': const DrivesDrawing([
    DriveFigure(name: 'sda', state: DriveState.used, spinning: true, size: '4 TB'),
    DriveFigure(name: 'sdb', state: DriveState.failing, spinning: true, size: '4 TB'),
    DriveFigure(name: 'nvme0n1', state: DriveState.used, life: 82, size: '1 TB'),
    DriveFigure(name: 'sdc', state: DriveState.free, life: 100, size: '500 GB'),
  ]),
  'stores': const StoresDrawing([
    StoreFigure(name: 'local', percent: 34),
    StoreFigure(name: 'nas', percent: 93, shared: true),
    StoreFigure(name: 'vault', ok: false, shared: true),
  ]),
  'floor_empty': const FloorDrawing('pve1', []),
  'floor_14': FloorDrawing('pve1', [
    for (var i = 0; i < 14; i++)
      Block('vm-$i', Look.values[i % Look.values.length], kind: BlockKind.values[i % BlockKind.values.length]),
  ]),
  for (final container in [false, true])
    'machine_$container': MachineDrawing(
      MachineFigures(
        name: 'web-server',
        container: container,
        look: container ? Look.stopped : Look.running,
        cores: 4,
        cpu: 60,
        memory: 45,
        disks: const [('scsi0', 40), ('scsi1', null), ('virtio2', 95)],
        nets: 2,
        traffic: true,
        busyDisks: true,
      ),
    ),
  'stack_0': StackDrawing('empty', const []),
  'stack_1': StackDrawing('one', _units(1, Look.running)),
  'stack_16': StackDrawing('big', _units(16, Look.running)),
  'stack_40': StackDrawing('huge', _units(40, Look.running)),
  for (final link in Link.values) 'glyph_server_${link.name}': ServerGlyph(link),
};

/// A drawing on its own, in either theme.
Future<void> _pump(WidgetTester tester, Widget child, {bool dark = false, bool still = false}) => tester.pumpWidget(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildTheme(dark ? Palette.dark : Palette.light),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  ),
);

void main() {
  final screenshots = Platform.environment['SCREENSHOTS'] == '1';
  setUpAll(loadFonts);

  for (final dark in [false, true]) {
    testWidgets('every drawing paints in the ${dark ? 'dark' : 'light'} theme', (tester) async {
      tester.view.physicalSize = const Size(1500, 6400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(
        tester,
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final e in _all.entries)
              SizedBox(
                width: e.key.startsWith('glyph') ? 90 : 350,
                child: Column(children: [DrawingView(e.value), Text(e.key)]),
              ),
          ],
        ),
        dark: dark,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      if (screenshots) {
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('../goldens/drawings_${dark ? 'dark' : 'light'}.png'),
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('drawings stay inside their bounds', () {
    for (final e in _all.entries) {
      expect(e.value.bounds.width, greaterThan(0), reason: e.key);
      expect(e.value.bounds.height.isFinite, isTrue, reason: e.key);
      expect(e.value.label, isNotEmpty, reason: e.key);
    }
  });

  test('the frame holds every service it is given, up to its cap', () {
    for (var n = 1; n <= 60; n++) {
      final d = StackDrawing('s', _units(n, Look.running));
      expect(d.tiers * d.bays, greaterThanOrEqualTo(d.units.length), reason: '$n services');
      expect(d.units.length, n > StackDrawing.cap ? StackDrawing.cap : n);
    }
    expect(StackDrawing('s', _units(30, Look.running)).label, endsWith('and 6 more'));
  });

  test('down on purpose and down from an outage read differently', () {
    expect(StackDrawing('s', _units(1, Look.down)).label, 'Drawing of s: service-0 down');
    expect(StackDrawing('s', _units(1, Look.lost)).label, 'Drawing of s: service-0 down from an outage');
  });

  testWidgets('a tap on a sled picks its server', (tester) async {
    final rack = RackDrawing(_servers(11));
    int? picked;
    await _pump(tester, SizedBox(width: 380, child: DrawingView(rack, picked: 0, onPick: (i) => picked = i)));
    final box = tester.getRect(find.byType(CustomPaint).last);
    final scale = box.width / rack.bounds.width;
    // The middle of each front, from the top sled down.
    for (var i = 0; i < 11; i++) {
      final z = (10 - i) * 15 + 2 + 7.0;
      final world = Offset((48 - 56.4) * 0.866, (48 + 56.4) * 0.5 - z);
      await tester.tapAt(box.topLeft + (world - rack.bounds.topLeft) * scale);
      expect(picked, i);
    }
  });

  testWidgets('motion runs only while it means something', (tester) async {
    bool ticking() => tester.binding.transientCallbackCount > 0;
    const busy = Unit('a', Look.busy), done = Unit('a', Look.running);
    await _pump(tester, DrawingView(StackDrawing('s', const [busy])));
    expect(ticking(), isTrue);
    await _pump(tester, DrawingView(StackDrawing('s', const [done])));
    await tester.pump(const Duration(seconds: 1));
    expect(ticking(), isFalse);
    await _pump(tester, DrawingView(StackDrawing('s', const [busy])), still: true);
    await tester.pump(const Duration(seconds: 1));
    expect(ticking(), isFalse, reason: 'animations are turned off');
  });
}
