import 'package:flutter/widgets.dart';

import '../../core/models/resources.dart';
import '../widgets/status.dart';
import 'containers.dart';
import 'drawing.dart';
import 'servers.dart';

/// How a container in Komodo's [state] is drawn. [lost] says that what is
/// down went down by itself, like in an outage, and not on purpose.
Look lookOf(String state, {bool lost = false}) {
  final s = state.toLowerCase().replaceAll('_', ' ').trim();
  return switch (s) {
    'down' || 'not deployed' || 'notdeployed' || 'missing' || 'removing' => lost ? Look.lost : Look.down,
    // It ended with an error: the container is still there.
    'stopped' || 'exited' => lost ? Look.unhealthy : Look.stopped,
    'paused' => Look.paused,
    'unhealthy' || 'dead' => Look.unhealthy,
    'unknown' || '' => lost ? Look.lost : Look.unknown,
    _ => switch (toneOf(state)) {
      Tone.success => Look.running,
      Tone.busy => Look.busy,
      Tone.danger => Look.unhealthy,
      _ => Look.stopped,
    },
  };
}

Link linkOf(ResourceItem server) => switch (toneOf(server.state)) {
  Tone.danger => Link.lost,
  _ when server.state == 'Disabled' => Link.disabled,
  _ when server.info.has('stats') => Link.ok,
  _ => Link.unknown,
};

/// The readings of [server] for its drawing, from [stats] or else from the
/// snapshot in the server list.
ServerFigures figuresOf(ResourceItem server, {SystemStatsView? stats}) {
  final link = linkOf(server);
  final s = stats ?? SystemStatsView(server.info.obj('stats'));
  double percent(double v) => v.isFinite ? v.clamp(0, 100).toDouble() : 0;
  final disks = [
    for (final d in s.disks)
      if (d.number('total_gb') > 0) percent(d.number('used_gb') / d.number('total_gb') * 100),
  ];
  return ServerFigures(
    name: server.name,
    link: link,
    cpu: percent(s.cpu),
    memory: percent(s.memPercent),
    disk: percent(s.diskPercent),
    disks: disks.isEmpty && s.diskTotalGb > 0 ? [percent(s.diskPercent)] : disks,
    traffic: (s.networkIn ?? 0) + (s.networkOut ?? 0) > 0,
  );
}

/// A drawing at the size of a list row's icon. The row says the state in
/// words, so screen readers skip it.
class RowGlyph extends StatelessWidget {
  const RowGlyph(this.drawing, {super.key});

  RowGlyph.container(Look look, {super.key}) : drawing = ContainerGlyph(look);
  RowGlyph.server(Link link, {super.key}) : drawing = ServerGlyph(link);

  final Drawing drawing;

  static const width = 44.0;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(width: width, child: DrawingView(drawing)),
  );
}
