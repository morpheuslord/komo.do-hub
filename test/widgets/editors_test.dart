import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:komodo_hub/core/files/text_file.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/core/util/format.dart';
import 'package:komodo_hub/features/deployments/deployment_editor_screen.dart';
import 'package:komodo_hub/features/resources/resource_detail_screen.dart';
import 'package:komodo_hub/features/servers/server_detail_screen.dart';
import 'package:komodo_hub/features/stacks/stack_detail_screen.dart';
import 'package:komodo_hub/features/stacks/stack_editor_screen.dart';
import 'package:komodo_hub/ui/widgets/code_editor.dart';

import '../support/fake_client.dart';
import '../support/harness.dart';

/// Creating, editing and deleting from the app: the requests sent to Core
/// and the confirmations before them.
void main() {
  setUpAll(loadFonts);

  // Lets pending animations and timers finish before teardown.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  Finder editor(String label) => find.descendant(
    of: find.byWidgetPredicate((w) => w is CodeEditor && w.semanticLabel == label),
    matching: find.byType(TextField),
  );

  /// Scrolls the screen until [target] is built, then types into it.
  Future<void> typeInto(WidgetTester tester, Finder target, String text) async {
    await tester.scrollUntilVisible(
      target,
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first,
    );
    await tester.enterText(target, text);
    await tester.pump();
  }

  Future<void> chooseServer(WidgetTester tester, String name) async {
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await settle(tester, frames: 6);
    await tester.tap(find.text(name).last);
    await settle(tester, frames: 6);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  testWidgets('creating a stack sends CreateStack and opens the new stack', (tester) async {
    final client = FakeKomodoClient();
    await pumpRouted(
      tester,
      client: client,
      location: '/new',
      routes: [
        GoRoute(path: '/new', builder: (_, _) => const StackCreateScreen()),
        GoRoute(
          path: '/stacks/:id',
          builder: (_, s) => Scaffold(body: Text('stack ${s.pathParameters['id']}')),
        ),
      ],
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'web');
    await chooseServer(tester, 'atlas');
    const compose = 'services:\n  web:\n    image: nginx:latest';
    await tester.enterText(editor('Compose file'), compose);
    await settle(tester, frames: 2);
    await tapText(tester, 'Create stack');

    expect(client.writes, hasLength(1));
    final call = client.writes.single;
    expect(call.type, 'CreateStack');
    expect(call.params, {
      'name': 'web',
      'config': {'server_id': 's1', 'file_contents': compose},
    });
    expect(find.text('stack new-1'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('creating a stack from a repo sends the git fields', (tester) async {
    final client = FakeKomodoClient();
    await pumpRouted(
      tester,
      client: client,
      location: '/new',
      routes: [
        GoRoute(path: '/new', builder: (_, _) => const StackCreateScreen()),
        GoRoute(
          path: '/stacks/:id',
          builder: (_, s) => const Scaffold(body: Text('opened')),
        ),
      ],
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'media');
    await chooseServer(tester, 'kestrel');
    await tester.tap(find.text('Git repo'));
    await settle(tester, frames: 3);
    await tester.enterText(find.widgetWithText(TextFormField, 'Repo'), 'morpheuslord/homelab');
    await tester.enterText(find.widgetWithText(TextFormField, 'Compose files'), 'media/compose.yaml');
    await tapText(tester, 'Create stack');

    expect(client.writes.single.params, {
      'name': 'media',
      'config': {
        'server_id': 's2',
        'git_provider': 'github.com',
        'repo': 'morpheuslord/homelab',
        'branch': 'main',
        'file_paths': ['media/compose.yaml'],
      },
    });
    await finish(tester);
  });

  testWidgets('a stack needs a name and a server before it is created', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackCreateScreen(), client: client);
    await tester.enterText(editor('Compose file'), 'services:\n  a:\n    image: b');
    await tapText(tester, 'Create stack');
    expect(client.calls, isEmpty);
    expect(find.text('Give the stack a name'), findsOneWidget);
    expect(find.text('Choose a server'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('saving a stack sends only the changed compose file and environment', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
    expect(find.text('No changes'), findsOneWidget);

    const compose = 'services:\n  jellyfin:\n    image: jellyfin/jellyfin:10.12';
    await tester.enterText(editor('Compose file'), compose);
    await settle(tester, frames: 2);
    expect(find.text('Unsaved changes'), findsOneWidget);

    await tester.tap(find.text('Environment'));
    await settle(tester);
    await tester.enterText(editor('Environment'), 'TZ=UTC\nPUID=1000');
    await settle(tester, frames: 2);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
    await settle(tester);

    expect(client.calls, hasLength(1));
    expect(client.calls.single.api, 'write');
    expect(client.calls.single.type, 'UpdateStack');
    expect(client.calls.single.params, {
      'id': 'st2',
      'config': {'file_contents': compose, 'environment': 'TZ=UTC\nPUID=1000'},
    });
    expect(find.text('No changes'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('save and deploy saves, then runs DeployStack', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
    await tester.enterText(editor('Compose file'), 'services:\n  jellyfin:\n    image: jellyfin/jellyfin:latest');
    await settle(tester, frames: 2);

    await tester.tap(find.widgetWithText(FilledButton, 'Save and deploy'));
    await settle(tester);
    expect(find.text('Save and deploy jellyfin?'), findsOneWidget);
    expect(client.calls, isEmpty);

    await tester.tap(find.widgetWithText(FilledButton, 'Save and deploy').last);
    await settle(tester);

    expect([for (final c in client.calls) '${c.api}/${c.type}'], ['write/UpdateStack', 'execute/DeployStack']);
    expect(client.calls.last.params, {'stack': 'st2'});
    await finish(tester);
  });

  testWidgets('changing settings sends those fields', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
    await tester.tap(find.text('Settings'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextFormField, 'Project name'), 'media');
    await tester.ensureVisible(find.text('Pull images first'));
    await tester.tap(find.text('Pull images first'));
    await settle(tester, frames: 3);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
    await settle(tester);
    expect(client.writes.single.params, {
      'id': 'st2',
      'config': {'project_name': 'media', 'auto_pull': false},
    });
    await finish(tester);
  });

  testWidgets('a stack from a repo shows its file read only, with a warning', (tester) async {
    await pumpScreen(tester, const StackEditScreen(id: 'st1'));
    expect(find.textContaining('can’t be edited here'), findsOneWidget);
    expect(find.text('immich/compose.yaml'), findsOneWidget);
    final field = tester.widget<TextField>(editor('immich/compose.yaml'));
    expect(field.readOnly, isTrue);
    await finish(tester);
  });

  testWidgets('leaving with unsaved edits asks first', (tester) async {
    await pumpRouted(
      tester,
      location: '/edit',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('stack screen')),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (_, _) => const StackEditScreen(id: 'st2'),
            ),
          ],
        ),
      ],
    );
    await tester.enterText(editor('Compose file'), 'services: {}');
    await settle(tester, frames: 2);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('stack screen'), findsNothing);

    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
    await settle(tester);
    expect(find.text('stack screen'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('deleting a stack waits for its name to be typed', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackDetailScreen(id: 'st1'), client: client);
    await tester.tap(find.byTooltip('More steps'));
    await settle(tester, frames: 4);
    await tester.tap(find.text('Delete'));
    await settle(tester);

    expect(find.text('Delete immich?'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Delete immich');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(confirm);
    await settle(tester, frames: 3);
    expect(client.calls, isEmpty);

    await tester.enterText(find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)), 'immich');
    await settle(tester, frames: 2);
    await tester.tap(confirm);
    await settle(tester);

    expect(client.calls.single.type, 'DeleteStack');
    expect(client.calls.single.params, {'id': 'st1'});
    await finish(tester);
  });

  testWidgets('creating a deployment sends Komodo’s text formats', (tester) async {
    final client = FakeKomodoClient();
    await pumpRouted(
      tester,
      client: client,
      location: '/new',
      routes: [
        GoRoute(path: '/new', builder: (_, _) => const DeploymentEditorScreen()),
        GoRoute(
          path: '/deployments/:id',
          builder: (_, s) => Scaffold(body: Text('deployment ${s.pathParameters['id']}')),
        ),
      ],
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'kuma');
    await chooseServer(tester, 'atlas');
    await tester.enterText(find.widgetWithText(TextFormField, 'Image'), 'louislam/uptime-kuma:2');
    await tester.enterText(find.widgetWithText(TextFormField, 'Network'), 'bridge');
    await typeInto(tester, editor('Ports'), '3001:3001');
    await typeInto(tester, editor('Volumes'), '/srv/kuma:/app/data');
    await typeInto(tester, editor('Environment'), 'TZ=UTC');
    await settle(tester, frames: 2);
    await tapText(tester, 'Create deployment');

    expect(client.writes.single.type, 'CreateDeployment');
    expect(client.writes.single.params, {
      'name': 'kuma',
      'config': {
        'server_id': 's1',
        'image': {
          'type': 'Image',
          'params': {'image': 'louislam/uptime-kuma:2'},
        },
        'network': 'bridge',
        'ports': '3001:3001',
        'volumes': '/srv/kuma:/app/data',
        'environment': 'TZ=UTC',
      },
    });
    expect(find.text('deployment new-1'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('editing a deployment sends UpdateDeployment, then Deploy', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const DeploymentEditorScreen(id: 'd1'), client: client);
    await tester.enterText(find.widgetWithText(TextFormField, 'Image'), 'louislam/uptime-kuma:2.1');
    await typeInto(tester, editor('Environment'), 'TZ=UTC');
    await settle(tester, frames: 2);
    await tester.tap(find.widgetWithText(FilledButton, 'Save and deploy'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save and deploy').last);
    await settle(tester);

    expect(client.calls.first.type, 'UpdateDeployment');
    expect(client.calls.first.params, {
      'id': 'd1',
      'config': {
        'image': {
          'type': 'Image',
          'params': {'image': 'louislam/uptime-kuma:2.1'},
        },
        'environment': 'TZ=UTC',
      },
    });
    expect(client.calls.last.type, 'Deploy');
    expect(client.calls.last.params, {'deployment': 'd1'});
    await finish(tester);
  });

  testWidgets('a failed save keeps the edits', (tester) async {
    final client = FakeKomodoClient(failWrites: true);
    await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
    await tester.enterText(editor('Compose file'), 'services:\n  a:\n    image: b');
    await settle(tester, frames: 2);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
    await settle(tester);
    expect(client.writes, hasLength(1));
    expect(find.text('Unsaved changes'), findsOneWidget);
    expect(find.textContaining('failed: Not allowed'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a sync refreshes its pending changes from the menu', (tester) async {
    final fixtures = demoFixtures()
      ..['GetResourceSync y1'] = {
        '_id': {r'$oid': 'y1'},
        'name': 'homelab-sync',
        'config': {'repo': 'morpheuslord/homelab'},
      }
      ..['ListResourceSyncs'] = [
        {
          'id': 'y1',
          'name': 'homelab-sync',
          'info': {'state': 'Ok'},
        },
      ];
    final client = FakeKomodoClient(fixtures: fixtures);
    await pumpScreen(
      tester,
      const ResourceDetailScreen(kind: ResourceKind.sync, id: 'y1'),
      client: client,
    );
    await tester.tap(find.byTooltip('More steps'));
    await settle(tester, frames: 4);
    await tester.tap(find.text('Refresh pending changes'));
    await settle(tester);
    expect(client.calls.single.type, 'RefreshResourceSyncPending');
    expect(client.calls.single.params, {'sync': 'y1'});
    await finish(tester);
  });

  testWidgets('a server prunes its build cache after a confirm', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const ServerDetailScreen(id: 's1'), client: client);
    await tester.tap(find.byTooltip('More steps'));
    await settle(tester, frames: 4);
    await tester.tap(find.text('Prune build cache'));
    await settle(tester);
    expect(client.calls, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Prune build cache'));
    await settle(tester);
    expect(client.calls.single.type, 'PruneDockerBuilders');
    expect(client.calls.single.params, {'server': 's1'});
    await finish(tester);
  });

  /// Puts [text] on the clipboard and pastes it over all of [target], the
  /// way the toolbar's Paste does.
  Future<void> pasteOver(WidgetTester tester, Finder target, String text) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async => c.method == 'Clipboard.getData' ? {'text': text} : null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final state = tester.state<EditableTextState>(find.descendant(of: target, matching: find.byType(EditableText)))
      ..selectAll(SelectionChangedCause.toolbar);
    await state.pasteText(SelectionChangedCause.toolbar);
    await settle(tester, frames: 3);
  }

  /// A phone picking [name] with [text] in it.
  void phoneHas(WidgetTester tester, String name, String text) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      TextFilePicker.channel,
      (_) async => {'name': name, 'bytes': Uint8List.fromList(utf8.encode(text))},
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(TextFilePicker.channel, null));
  }

  String longCompose(int lines) =>
      ['services:', for (var i = 2; i <= lines; i++) '  # ── line $i ─→ ${'x' * (i % 90)}'].join('\n');

  for (final lines in [505, 3000]) {
    testWidgets('a pasted compose file of $lines lines is shown and saved whole', (tester) async {
      final client = FakeKomodoClient();
      await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
      final text = longCompose(lines);
      await pasteOver(tester, editor('Compose file'), text);

      // Every line has a row of its own beside its number, none wrapped.
      final field = tester.state<EditableTextState>(
        find.descendant(of: editor('Compose file'), matching: find.byType(EditableText)),
      );
      expect(field.renderEditable.size.height, lines * field.renderEditable.preferredLineHeight);
      await tapText(tester, 'Save');
      expect(client.writes.single.params['config'], {'file_contents': text});

      // Back at the top, the count above the editor.
      final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
      tester.state<ScrollableState>(list).position.jumpTo(0);
      await settle(tester, frames: 3);
      expect(find.textContaining('${Fmt.count(lines)} lines · '), findsOneWidget);
      await finish(tester);
    });
  }

  testWidgets('a file from the phone replaces the compose file, and undo brings it back', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
    final before = tester.widget<TextField>(editor('Compose file')).controller!.text;
    final text = '${longCompose(700)}\n';
    phoneHas(tester, 'media.yaml', text);

    await tapText(tester, 'Replace with a file');
    expect(tester.widget<TextField>(editor('Compose file')).controller!.text, text);
    expect(find.text('Loaded media.yaml, 700 lines. Not saved yet'), findsOneWidget);
    expect(client.writes, isEmpty);

    await tapText(tester, 'Undo');
    expect(tester.widget<TextField>(editor('Compose file')).controller!.text, before);

    await tapText(tester, 'Replace with a file');
    await tapText(tester, 'Save');
    expect(client.writes.single.params['config'], {'file_contents': text});
    await finish(tester);
  });

  testWidgets('an .env from the phone replaces only the environment', (tester) async {
    final client = FakeKomodoClient();
    await pumpScreen(tester, const StackEditScreen(id: 'st2'), client: client);
    await tester.tap(find.text('Environment'));
    await settle(tester);
    phoneHas(tester, '.env', 'A=1\r\nB=2\r\n');
    await tapText(tester, 'Replace with a file');
    await tapText(tester, 'Save');
    expect(client.writes.single.params['config'], {'environment': 'A=1\nB=2\n'});
    await finish(tester);
  });

  testWidgets('a file that isn’t text leaves the editor as it was', (tester) async {
    await pumpScreen(tester, const StackEditScreen(id: 'st2'));
    final before = tester.widget<TextField>(editor('Compose file')).controller!.text;
    phoneHas(tester, 'photo.jpg', 'a\u0000b');
    await tapText(tester, 'Replace with a file');
    expect(tester.widget<TextField>(editor('Compose file')).controller!.text, before);
    expect(find.text('That isn’t a text file'), findsOneWidget);
    await finish(tester);
  });
}
