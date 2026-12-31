import '../../core/models/resources.dart';
import '../../core/util/format.dart';

/// Steps that end in the same thing each time, so that a later one that
/// worked makes up for one that failed. Steps on a single container are not
/// in here: their Update only names the server.
const _repeats = {
  'DeployStack', 'PullStack', 'StartStack', 'RestartStack', 'StopStack', 'DestroyStack', //
  'Deploy', 'PullDeployment', 'StartDeployment', 'RestartDeployment', 'StopDeployment', 'DestroyDeployment', //
  'RunBuild', 'CloneRepo', 'PullRepo', 'BuildRepo', 'RunProcedure', 'RunAction', 'RunSync',
};

bool canRepeat(UpdateItem u) => _repeats.contains(u.operation) && u.targetId.isNotEmpty;

/// When the same step worked on the same thing after [u] failed, by the
/// updates in [among]. Null when [u] didn't fail or nothing shows it.
int? workedAfter(UpdateItem u, Iterable<UpdateItem> among) {
  if (u.inProgress || u.success || !canRepeat(u)) return null;
  int? last;
  for (final o in among) {
    if (o.inProgress || !o.success || o.startTs <= u.startTs || o.startTs <= (last ?? 0)) continue;
    if (o.operation == u.operation && o.targetId == u.targetId && o.targetType == u.targetType) last = o.startTs;
  }
  return last;
}

/// A failure with its age, so that an old one doesn't look like a new one.
String failedWords(UpdateItem u) => u.startTs <= 0 ? 'Failed' : 'Failed ${Fmt.agoWords(u.endTs ?? u.startTs)}';
