import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../registry.dart';
import '../state/systems.dart';

/// A part of a server that has a name of its own, like an environment of
/// Portainer. Pages opened from below it stay in it, so that a question
/// before a step can say where the step happens.
class Whereabouts extends InheritedWidget {
  const Whereabouts({super.key, required this.name, required super.child});

  final String name;

  static String? of(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<Whereabouts>()?.widget as Whereabouts?)?.name;

  static WidgetBuilder carry(BuildContext context, Widget page) {
    final name = of(context);
    return (_) => name == null ? page : Whereabouts(name: name, child: page);
  }

  @override
  bool updateShouldNotify(Whereabouts old) => old.name != name;
}

/// The server a step happens on, in words: "On home (Portainer), in lab".
String whereLine(BuildContext context, String system) {
  final saved = ProviderScope.containerOf(context, listen: false).read(systemsProvider).byId(system);
  if (saved == null) return '';
  final part = Whereabouts.of(context);
  final name = systemType(saved.type)?.name ?? saved.type;
  return 'On ${saved.name} ($name)${part == null || part == saved.name ? '' : ', in $part'}';
}
