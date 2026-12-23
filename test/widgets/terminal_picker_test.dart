import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/sockets.dart';
import 'package:komodo_hub/features/terminal/terminal_screen.dart';

import '../support/fake_client.dart';
import '../support/harness.dart';

void main() {
  testWidgets('a server with no terminal offers to create one', (tester) async {
    final client = FakeKomodoClient(fixtures: {...demoFixtures(), 'ListTerminals': <Object>[]});
    await pumpScreen(
      tester,
      const TerminalScreen(target: ServerTerminal('srv', name: 'box')),
      client: client,
    );
    expect(find.text('No terminal yet'), findsNothing);
    expect(find.text('Choose a terminal'), findsOneWidget);
    expect(find.textContaining('There is no terminal on this server yet'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'term'), findsOneWidget);
    expect(find.text('Create and open'), findsOneWidget);

    // A name that needs quoting is refused before anything is sent.
    await tester.enterText(find.widgetWithText(TextFormField, 'term'), 'bad name');
    await tester.tap(find.text('Create and open'));
    await tester.pump();
    expect(find.textContaining('Letters, digits'), findsOneWidget);
    expect(client.writes, isEmpty);
  });

  testWidgets('several terminals are listed to pick from', (tester) async {
    final client = FakeKomodoClient(
      fixtures: {
        ...demoFixtures(),
        'ListTerminals': [
          {'name': 'term', 'command': 'bash'},
          {'name': 'logs', 'command': 'sh'},
        ],
      },
    );
    await pumpScreen(
      tester,
      const TerminalScreen(target: ServerTerminal('srv', name: 'box')),
      client: client,
    );
    expect(find.text('Open a terminal'), findsOneWidget);
    expect(find.text('logs'), findsOneWidget);
    expect(find.text('New terminal'), findsOneWidget);
    expect(find.text('Create and open'), findsNothing);

    await tester.tap(find.text('New terminal'));
    await tester.pump();
    expect(find.widgetWithText(TextFormField, 'term-2'), findsOneWidget);
  });
}
