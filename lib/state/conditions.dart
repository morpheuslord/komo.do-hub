import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/resources.dart';
import '../core/util/format.dart';
import '../core/util/json.dart';
import '../ui/widgets/status.dart';
import 'data.dart';

/// How a resource is doing, and why: the state Komodo reports, read together
/// with what was last run on it and whether its server answers.
///
/// Komodo's `down` only says that a stack has no containers. Someone taking
/// it down on purpose is fine and shows in grey. A deploy that failed, a
/// crash or a server that doesn't answer is an outage and shows in red.
class Condition {
  const Condition({required this.tone, required this.label, this.reason, this.at, this.serverId});

  /// A resource whose state speaks for itself.
  Condition.plain(String state) : this(tone: toneOf(state), label: Fmt.state(state));

  final Tone tone;

  /// The state in a word or two.
  final String label;

  /// Why, when it's known, like `Taken down by cj`.
  final String? reason;

  /// When the step behind [reason] ran, in unix ms.
  final int? at;

  /// The server that causes this, when it's the server's outage.
  final String? serverId;

  bool get isOutage => tone == Tone.danger;

  /// The reason with its time, for a detail screen.
  String? get detail => reason == null || at == null ? reason : '$reason, ${Fmt.ago(at)}';
}

/// Steps that start a stack or deployment, and steps that stop it or take it
/// down, by the operation of their Update.
const _startSteps = {
  'DeployStack': 'deploy',
  'DeployStackService': 'deploy',
  'StartStack': 'start',
  'StartStackService': 'start',
  'RestartStack': 'restart',
  'RestartStackService': 'restart',
  'Deploy': 'deploy',
  'StartDeployment': 'start',
  'RestartDeployment': 'restart',
};
const _stopSteps = {
  'DestroyStack': 'Taken down',
  'DestroyStackService': 'Taken down',
  'StopStack': 'Stopped',
  'StopStackService': 'Stopped',
  'CancelStackDeploy': 'Deploy cancelled',
  'DestroyDeployment': 'Taken down',
  'StopDeployment': 'Stopped',
};

/// The states with nothing running, where the last step tells why.
bool _isDown(String state) => const {'down', 'not deployed', 'notdeployed'}.contains(state);
bool _isStopped(String state) => const {'stopped', 'exited'}.contains(state);

bool _oneService(UpdateItem step) => step.operation.endsWith('StackService');

String _norm(String state) => state.toLowerCase().replaceAll('_', ' ').trim();

/// Exit codes of a container that ended by itself without an error, or was
/// told to stop: 130, 137 and 143 are the signals `docker stop` and
/// `docker kill` send.
const _quietExits = {0, 130, 137, 143};

/// The exit code in a docker status like `Exited (1) 2 hours ago`.
int? exitCodeOf(String? status) {
  final m = RegExp(r'exited \((\d{1,9})\)', caseSensitive: false).firstMatch(status ?? '');
  return m == null ? null : int.parse(m[1]!);
}

/// The [Condition] of a stack or deployment.
///
/// [lastStep] is the newest finished start or stop step run on it from
/// Komodo, null when there is none; [historyKnown] is false while that isn't
/// known. [containerStatuses] are docker's words for its containers.
Condition conditionOf(
  ResourceItem item, {
  ResourceItem? server,
  UpdateItem? lastStep,
  bool historyKnown = true,
  Iterable<String?> containerStatuses = const [],
}) {
  final state = _norm(item.state);
  final label = Fmt.state(item.state);

  if (state == 'unknown') {
    // Komodo can't see the containers. Its server's state says why.
    if (server == null) return Condition.plain(item.state);
    if (_norm(server.state) == 'disabled') {
      return Condition(tone: Tone.idle, label: label, reason: 'Its server is disabled in Komodo');
    }
    if (toneOf(server.state) == Tone.danger) {
      return Condition(
        tone: Tone.danger,
        label: 'Unreachable',
        reason: 'Its server can’t be reached',
        serverId: server.id,
      );
    }
    if (server.info.has('err')) {
      return Condition(tone: Tone.danger, label: 'Unreachable', reason: 'Docker on its server isn’t answering');
    }
    return Condition.plain(item.state);
  }

  final down = _isDown(state);
  if (!down && !_isStopped(state)) return Condition.plain(item.state);

  final crash = down
      ? null
      : containerStatuses.map(exitCodeOf).nonNulls.where((c) => !_quietExits.contains(c)).firstOrNull;

  if (lastStep != null) {
    final stopped = _stopSteps[lastStep.operation];
    // Stopping one service doesn't explain the crash of another.
    if (stopped != null && (crash == null || !_oneService(lastStep))) {
      final by = lastStep.operator == 'unknown' ? '' : lastStep.operator;
      return Condition(
        tone: Tone.idle,
        label: label,
        reason: by.isEmpty ? stopped : '$stopped by $by',
        at: lastStep.startTs,
      );
    }
    final started = _startSteps[lastStep.operation];
    if (started != null && !lastStep.success) {
      return Condition(tone: Tone.danger, label: label, reason: 'The last $started failed', at: lastStep.startTs);
    }
  }

  if (down) {
    // Docker never removes containers by itself, so someone did.
    final reason = !historyKnown
        ? null
        : lastStep == null
        ? 'No deploy on record'
        : 'Its containers were removed on the server';
    return Condition(tone: Tone.idle, label: label, reason: reason);
  }

  if (crash != null) {
    return Condition(tone: Tone.danger, label: label, reason: 'Ended with exit code $crash');
  }
  return Condition(tone: Tone.idle, label: label);
}

/// The newest start and stop steps of these resources.
Query _stepsQuery(ResourceKind kind, List<String> ids) => Query('ListUpdates', {
  'query': {
    'target.type': kind.type,
    'target.id': {r'$in': ids},
    'operation': {
      r'$in': [..._startSteps.keys, ..._stopSteps.keys],
    },
  },
  'page': 0,
});

/// The conditions of every stack and deployment.
class Conditions {
  const Conditions(this._byKey);

  final Map<String, Condition> _byKey;

  static String _key(ResourceItem r) => '${r.kind.type}:${r.id}';

  Condition of(ResourceItem r) => _byKey[_key(r)] ?? Condition.plain(r.state);
}

final conditionsProvider = Provider.autoDispose<Conditions>((ref) {
  final servers = {
    for (final s in ref.watch(resourcesProvider(ResourceKind.server)).value ?? const <ResourceItem>[]) s.id: s,
  };
  final out = <String, Condition>{};
  for (final kind in const [ResourceKind.stack, ResourceKind.deployment]) {
    final items = ref.watch(resourcesProvider(kind)).value ?? const <ResourceItem>[];
    final quiet = [
      for (final r in items)
        if (_isDown(_norm(r.state)) || _isStopped(_norm(r.state))) r.id,
    ]..sort();

    final last = <String, UpdateItem>{};
    var known = false;
    if (quiet.isNotEmpty) {
      final res = J.of(ref.watch(queryProvider(_stepsQuery(kind, quiet))).value);
      // One page holds the newest 100 steps. With more, a resource that
      // isn't on it may still have an older one.
      known = res.has('updates') && res.intOrNull('next_page') == null;
      for (final u in res.objs('updates').map(UpdateItem.new)) {
        if (!u.inProgress) last.putIfAbsent(u.targetId, () => u);
      }
    }

    for (final r in items) {
      final step = last[r.id];
      var statuses = <String?>[r.status];
      final unexplained = step == null || !_stopSteps.containsKey(step.operation) || _oneService(step);
      if (kind == ResourceKind.stack && _isStopped(_norm(r.state)) && unexplained) {
        final services = ref.watch(queryProvider(Query('ListStackServices', {'stack': r.id}))).value;
        statuses = [for (final s in jList(services)) StackServiceItem(s).container?.status];
      }
      out[Conditions._key(r)] = conditionOf(
        r,
        server: servers[r.serverId],
        lastStep: step,
        historyKnown: known || step != null,
        containerStatuses: statuses,
      );
    }
  }
  return Conditions(out);
});
