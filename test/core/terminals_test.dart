import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/sockets.dart';
import 'package:komodo_hub/core/api/terminals.dart';

import '../support/fake_client.dart';

void main() {
  test('free names skip the taken ones', () {
    expect(freeTerminalName([]), 'term');
    expect(freeTerminalName(['term']), 'term-2');
    expect(freeTerminalName(['term', 'term-2', 'term-3']), 'term-4');
  });

  test('names that need quoting are refused', () {
    expect(terminalNamePattern.hasMatch('term'), isTrue);
    expect(terminalNamePattern.hasMatch('build_box-1.2'), isTrue);
    expect(terminalNamePattern.hasMatch(''), isFalse);
    expect(terminalNamePattern.hasMatch('-x'), isFalse);
    expect(terminalNamePattern.hasMatch('a b'), isFalse);
    expect(terminalNamePattern.hasMatch('a&b'), isFalse);
    expect(terminalNamePattern.hasMatch('a' * 65), isFalse);
  });

  test('listing asks for the target and reads each terminal', () async {
    final client = FakeKomodoClient(
      fixtures: {
        'ListTerminals': [
          {'name': 'term', 'command': 'bash', 'stored_size_kb': 1.5, 'created_at': 1700000000000},
          {'name': 'logs', 'command': 'sh'},
        ],
      },
    );
    final found = await client.listTerminals(const ServerTerminal('srv'));
    expect(found.map((t) => t.name), ['term', 'logs']);
    expect(found.first.command, 'bash');
    expect(found.first.createdAt, DateTime.fromMillisecondsSinceEpoch(1700000000000));
  });

  test('creating sends the name, target and command, and leaves an empty command out', () async {
    final client = FakeKomodoClient();
    await client.createTerminal(const ServerTerminal('srv'), name: 'term', command: ' bash ');
    await client.createTerminal(const ContainerTerminal('srv', 'web'), name: 'sh-1', command: '');
    expect(client.writes[0].type, 'CreateTerminal');
    expect(client.writes[0].params, {
      'name': 'term',
      'target': {
        'type': 'Server',
        'params': {'server': 'srv'},
      },
      'command': 'bash',
    });
    expect(client.writes[1].params.containsKey('command'), isFalse);
    expect(client.writes[1].params['target'], {
      'type': 'Container',
      'params': {'server': 'srv', 'container': 'web'},
    });
  });
}
