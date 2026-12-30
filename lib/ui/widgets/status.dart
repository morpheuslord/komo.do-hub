import 'package:flutter/material.dart';

import '../../core/util/format.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';

/// What a state means, which decides its colour.
enum Tone { success, warning, danger, busy, idle }

/// Maps any Komodo state (servers, stacks, containers, builds, alerts) to
/// a [Tone].
Tone toneOf(String state) {
  final s = state.toLowerCase().replaceAll('_', ' ').trim();
  const success = {'ok', 'running', 'healthy', 'success', 'up', 'complete'};
  const busy = {
    'deploying',
    'building',
    'cloning',
    'pulling',
    'syncing',
    'restarting',
    'removing',
    'stopping',
    'starting',
    'creating',
    'inprogress',
    'in progress',
    'queued',
    'pending',
  };
  const danger = {'notok', 'not ok', 'failed', 'error', 'dead', 'unhealthy', 'critical'};
  const warning = {'paused', 'partial', 'warning', 'unknown', 'created', 'missing'};
  if (success.contains(s)) return Tone.success;
  if (busy.contains(s)) return Tone.busy;
  if (danger.contains(s)) return Tone.danger;
  if (warning.contains(s)) return Tone.warning;
  // Stopped, exited, down, not deployed, disabled and anything else. What is
  // off may be off on purpose; conditions.dart tells when it is an outage.
  return Tone.idle;
}

Color toneColor(BuildContext context, Tone tone) {
  final t = context.palette.tones;
  return switch (tone) {
    Tone.success => t.success,
    Tone.warning => t.warning,
    Tone.danger => t.danger,
    Tone.busy => t.info,
    Tone.idle => t.neutral,
  };
}

/// A small status dot. It breathes only while something is actually
/// happening, like a deploy or a build.
class StatusDot extends StatefulWidget {
  const StatusDot(this.tone, {super.key, this.size = 8});

  final Tone tone;
  final double size;

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.tone == Tone.busy) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = toneColor(context, widget.tone);
    final reduce = MediaQuery.of(context).disableAnimations;
    final dot = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
    if (reduce || widget.tone != Tone.busy) return dot;
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
      child: dot,
    );
  }
}

/// A status dot followed by its state in words.
class StatusLabel extends StatelessWidget {
  const StatusLabel(this.state, {super.key, this.text, this.tone, this.dense = false});

  final String state;

  /// Overrides the words shown, keeping the colour of [state].
  final String? text;

  /// Overrides the tone of [state], for one whose reason is known.
  final Tone? tone;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final tone = this.tone ?? toneOf(state);
    final color = tone == Tone.idle ? context.palette.textSecondary : toneColor(context, tone);
    return Semantics(
      label: 'Status: ${text ?? Fmt.state(state)}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusDot(tone, size: dense ? 6 : 8),
          SizedBox(width: dense ? Space.x1 + 2 : Space.x2),
          Flexible(
            child: Text(
              text ?? Fmt.state(state),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (dense ? context.text.labelSmall : context.text.labelMedium)!.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// A quiet pill for counts and labels, with an optional tone.
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.tone, this.mono = false});

  final String label;
  final Tone? tone;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = tone == null ? p.textSecondary : toneColor(context, tone!);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.x2, vertical: 2),
      decoration: BoxDecoration(
        color: tone == null ? p.surfaceSunken : color.withValues(alpha: p.isDark ? 0.14 : 0.08),
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: mono
            ? TextStyle(fontFamily: Fonts.mono, fontSize: 11.5, color: color, height: 1.4)
            : context.text.labelSmall!.copyWith(color: color),
      ),
    );
  }
}
