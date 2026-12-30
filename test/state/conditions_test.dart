import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/state/conditions.dart';
import 'package:komodo_hub/ui/widgets/status.dart';

ResourceItem _stack(String state) => ResourceItem.parse(ResourceKind.stack, {
  'id': 'st',
  'name': 'web',
  'info': {'state': state, 'server_id': 's'},
});

ResourceItem _server(String state, {String? err}) => ResourceItem.parse(ResourceKind.server, {
  'id': 's',
  'name': 'N2-QOL',
  'info': {
    'state': state,
    'err': err == null ? null : {'error': err},
  },
});

UpdateItem _step(String operation, {bool success = true, String by = 'cj'}) => UpdateItem(
  J.of({'id': 'u', 'operation': operation, 'success': success, 'username': by, 'status': 'Complete', 'start_ts': 1000}),
);

void main() {
  group('down on purpose is grey', () {
    test('taken down from Komodo, with who did it', () {
      final c = conditionOf(_stack('down'), server: _server('Ok'), lastStep: _step('DestroyStack'));
      expect(c.tone, Tone.idle);
      expect(c.label, 'Down');
      expect(c.reason, 'Taken down by cj');
      expect(c.at, 1000);
    });

    test('stopped from Komodo, whatever its containers exited with', () {
      final c = conditionOf(_stack('stopped'), lastStep: _step('StopStack'), containerStatuses: ['Exited (1) 2 h ago']);
      expect((c.tone, c.reason), (Tone.idle, 'Stopped by cj'));
    });

    test('a user Komodo has no name for is left out', () {
      expect(conditionOf(_stack('down'), lastStep: _step('DestroyStack', by: 'unknown')).reason, 'Taken down');
    });

    test('a cancelled deploy', () {
      expect(conditionOf(_stack('down'), lastStep: _step('CancelStackDeploy')).tone, Tone.idle);
    });

    test('containers removed on the server, outside Komodo', () {
      final c = conditionOf(_stack('down'), server: _server('Ok'), lastStep: _step('DeployStack'));
      expect((c.tone, c.reason), (Tone.idle, 'Its containers were removed on the server'));
    });

    test('never deployed, or its history unknown', () {
      expect(conditionOf(_stack('down')).reason, 'No deploy on record');
      expect(conditionOf(_stack('down'), historyKnown: false).reason, isNull);
      expect(conditionOf(_stack('not_deployed')).tone, Tone.idle);
    });

    test('its server disabled in Komodo', () {
      final c = conditionOf(_stack('unknown'), server: _server('Disabled'));
      expect((c.tone, c.reason), (Tone.idle, 'Its server is disabled in Komodo'));
    });

    test('exited cleanly or told to stop outside Komodo', () {
      for (final code in [0, 130, 137, 143]) {
        final c = conditionOf(_stack('stopped'), containerStatuses: ['Exited ($code) 5 minutes ago']);
        expect(c.tone, Tone.idle, reason: '$code');
      }
    });
  });

  group('an outage is red', () {
    test('its server can’t be reached', () {
      final c = conditionOf(_stack('unknown'), server: _server('NotOk', err: 'timed out'));
      expect((c.tone, c.label, c.reason, c.serverId), (Tone.danger, 'Unreachable', 'Its server can’t be reached', 's'));
    });

    test('docker on its server doesn’t answer', () {
      final c = conditionOf(_stack('unknown'), server: _server('Ok', err: 'no docker socket'));
      expect((c.tone, c.serverId), (Tone.danger, null));
      expect(c.reason, contains('Docker on its server'));
    });

    test('the last deploy or start failed', () {
      expect(
        conditionOf(_stack('down'), lastStep: _step('DeployStack', success: false)).reason,
        'The last deploy failed',
      );
      final c = conditionOf(_stack('stopped'), lastStep: _step('StartStack', success: false));
      expect((c.tone, c.reason), (Tone.danger, 'The last start failed'));
    });

    test('its containers crashed', () {
      final c = conditionOf(
        _stack('stopped'),
        lastStep: _step('DeployStack'),
        containerStatuses: ['Exited (0) 1 hour ago', 'Exited (255) 1 hour ago'],
      );
      expect((c.tone, c.reason), (Tone.danger, 'Ended with exit code 255'));
    });

    test('stopping one service doesn’t excuse the crash of another', () {
      final c = conditionOf(
        _stack('stopped'),
        lastStep: _step('StopStackService'),
        containerStatuses: ['Exited (0) 1 hour ago', 'Exited (1) 1 minute ago'],
      );
      expect(c.tone, Tone.danger);
    });
  });

  test('every other state speaks for itself', () {
    expect(conditionOf(_stack('running')).tone, Tone.success);
    expect(conditionOf(_stack('unhealthy')).tone, Tone.danger);
    expect(conditionOf(_stack('deploying')).tone, Tone.busy);
    expect(conditionOf(_stack('unknown')).tone, Tone.warning);
    expect(conditionOf(_stack('unknown'), server: _server('Ok')).tone, Tone.warning);
  });

  test('exit codes are read from docker’s words only', () {
    expect(exitCodeOf('Exited (137) 3 days ago'), 137);
    expect(exitCodeOf('Up 3 days (healthy)'), isNull);
    expect(exitCodeOf(null), isNull);
  });
}
