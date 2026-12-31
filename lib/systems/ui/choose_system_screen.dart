import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';
import 'system_choices.dart';

/// Picks the kind of system to connect. All of them look the same.
class ChooseSystemScreen extends StatelessWidget {
  const ChooseSystemScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Choose a system')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x8),
            children: [
              for (final c in systemChoices)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x2),
                  child: Panel(
                    onTap: () => context.push(c.route),
                    padding: const EdgeInsets.fromLTRB(Space.x3, Space.x3, Space.x4, Space.x3),
                    child: Row(
                      children: [
                        ExcludeSemantics(child: SizedBox(width: 64, child: DrawingView(SystemMark(c.mark)))),
                        const SizedBox(width: Space.x4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(c.name, style: context.text.titleMedium),
                              const SizedBox(height: 2),
                              Text(c.summary, style: context.text.bodySmall),
                            ],
                          ),
                        ),
                        const SizedBox(width: Space.x2),
                        Icon(Ic.chevronRight, size: 18, color: p.textMuted),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: Space.x2),
              Text(
                'You can connect several of each, and add the others later',
                style: context.text.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
