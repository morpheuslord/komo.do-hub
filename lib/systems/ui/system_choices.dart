import 'package:flutter/material.dart';

import '../../router.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/systems.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../registry.dart';

/// One kind of system as the app presents it: Komodo and the others alike.
class SystemChoice {
  const SystemChoice({
    required this.name,
    required this.shortName,
    required this.summary,
    required this.mark,
    required this.route,
  });

  final String name;
  final String shortName;
  final String summary;
  final MarkShape mark;

  /// Its sign-in page.
  final String route;
}

const komodoChoice = SystemChoice(
  name: 'Komodo',
  shortName: 'Komodo',
  summary: 'Servers, stacks, containers and builds',
  mark: MarkShape.server,
  route: Routes.addKomodo,
);

/// Everything that can be connected, in the order it is offered.
final systemChoices = <SystemChoice>[
  komodoChoice,
  for (final t in systemTypes)
    SystemChoice(name: t.name, shortName: t.shortName, summary: t.summary, mark: t.mark, route: Routes.newSystem(t.id)),
];

/// The top of a sign-in page: which system it is for.
class SystemHeader extends StatelessWidget {
  const SystemHeader({super.key, required this.mark, required this.summary});

  final MarkShape mark;
  final String summary;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.x5),
    child: Row(
      children: [
        ExcludeSemantics(child: SizedBox(width: 64, child: DrawingView(SystemMark(mark)))),
        const SizedBox(width: Space.x4),
        Expanded(
          child: Text(summary, style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary)),
        ),
      ],
    ),
  );
}

/// The last line of a sign-in page.
class SignInPromise extends StatelessWidget {
  const SignInPromise({super.key});

  @override
  Widget build(BuildContext context) => Text(
    'Your sign-in is saved encrypted on this phone and sent only to the server you add',
    style: context.text.bodySmall,
  );
}
