import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/icons.dart';
import '../../ui/widgets/surfaces.dart';
import '../registry.dart';
import '../state/systems.dart';

/// The first screen of one connection, which its kind draws.
class SystemHomeScreen extends ConsumerWidget {
  const SystemHomeScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(systemsProvider.select((s) => s.loaded));
    final profile = ref.watch(systemProfileProvider(id));
    final type = profile == null ? null : systemType(profile.type);
    if (type == null) {
      return Scaffold(
        appBar: AppBar(),
        body: loaded
            ? const EmptyState(icon: Ic.unplug, title: 'This connection was removed')
            : const Center(child: CircularProgressIndicator(strokeWidth: 1.5)),
      );
    }
    return type.home(id);
  }
}
