import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/models/resources.dart';
import 'package:komodo_hub/core/util/json.dart';
import 'package:komodo_hub/features/updates/past.dart';
import 'package:komodo_hub/features/updates/update_detail_screen.dart';
import 'package:komodo_hub/features/updates/updates_screen.dart';
import 'package:komodo_hub/ui/widgets/status.dart';

import '../support/fake_client.dart';
import '../support/harness.dart';

Map<String, Object> _update(String id, String operation, int minutesAgo, {bool ok = false, String target = 'st1'}) => {
  'id': id,
  'operation': operation,
  'start_ts': DateTime.now().millisecondsSinceEpoch - minutesAgo * 60000 - 1000,
  'success': ok,
  'status': 'Complete',
  'username': 'cj',
  'target': {'type': 'Stack', 'id': target},
};

void main() {
  setUpAll(loadFonts);

  test('an update that failed is in the past once the same step worked on the same thing', () {
    UpdateItem item(String op, int ago, {bool ok = false, String target = 'st1'}) =>
        UpdateItem(J(_update('x', op, ago, ok: ok, target: target)));
    final failed = item('DeployStack', 60);
    expect(workedAfter(failed, [item('DeployStack', 5, ok: true)]), isNotNull);
    expect(workedAfter(failed, [item('DeployStack', 90, ok: true)]), isNull);
    expect(workedAfter(failed, [item('DeployStack', 5)]), isNull);
    expect(workedAfter(failed, [item('DeployStack', 5, ok: true, target: 'st2')]), isNull);
    expect(workedAfter(failed, [item('StopStack', 5, ok: true)]), isNull);
    // The Update names the server and not which container it was.
    expect(workedAfter(item('StartContainer', 60), [item('StartContainer', 5, ok: true)]), isNull);
  });

  testWidgets('the list and the page of an update say so', (tester) async {
    final old = _update('old', 'DeployStack', 3 * 1440);
    final client = FakeKomodoClient(
      fixtures: {
        ...demoFixtures(),
        'ListUpdates': {
          'updates': [_update('stop', 'StopStack', 10), _update('new', 'DeployStack', 60, ok: true), old],
        },
        'GetUpdate': old,
      },
    );
    await pumpScreen(tester, const UpdatesScreen(), client: client);
    expect(find.text('Failed · cj'), findsOneWidget);
    expect(find.text('Failed, worked later · cj'), findsOneWidget);
    await pumpScreen(tester, const UpdateDetailScreen(id: 'old'), client: client);
    expect(tester.widget<StatusLabel>(find.widgetWithText(StatusLabel, 'Failed 3 days ago')).tone, Tone.idle);
    expect(find.text('The same step worked 1 hour ago, so this error is in the past'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
