import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/system_api.dart';
import 'models.dart';

const _list = '/resources/list', _settings = '/remotes/remote', _status = '/remotes/status';

/// Every server Datacenter Manager looks after, with everything on it.
AsyncValue<List<Remote>> watchRemotes(WidgetRef ref, String system) {
  final list = watchGet(ref, system, _list);
  final settings = watchGet(ref, system, _settings).value;
  final status = watchGet(ref, system, _status).value;
  return list.whenData((l) => readRemotes(list: l, settings: settings, status: status));
}

Future<void> refreshRemotes(WidgetRef ref, String system) =>
    Future.wait([refreshGet(ref, system, _list), refreshGet(ref, system, _settings), refreshGet(ref, system, _status)]);
