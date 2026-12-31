import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_name.dart';
import '../../router.dart';
import '../../systems/ui/system_choices.dart';
import '../../ui/drawings/drawing.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/privacy_link.dart';
import '../../ui/widgets/surfaces.dart';

/// The first screen of an app without a connection. Its rack has a place for
/// every kind of system, not lit yet.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  Timer? _timer;
  int _shown = 0;

  /// Pulls out one place after the other, unless animations are off.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) return;
    _timer = Timer.periodic(const Duration(milliseconds: 2400), (_) {
      setState(() => _shown = (_shown + 1) % systemChoices.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: LayoutBuilder(
              builder: (context, room) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: room.maxHeight),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.x5, Space.x6, Space.x5, Space.x4),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Align(alignment: Alignment.centerLeft, child: AppMark(size: 48)),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: Space.x6),
                          child: ExcludeSemantics(
                            child: Center(
                              child: DrawingView(
                                RackDrawing([
                                  for (final c in systemChoices) ServerFigures(name: c.shortName, link: Link.unknown),
                                ]),
                                maxWidth: 320,
                                maxHeight: (room.maxHeight * 0.44 / MediaQuery.textScalerOf(context).scale(1)).clamp(
                                  130,
                                  360,
                                ),
                                picked: _shown,
                              ),
                            ),
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Welcome to $appName', style: context.text.headlineMedium),
                            const SizedBox(height: Space.x2),
                            Text(
                              'Manage your Komodo, Proxmox and Portainer servers from your phone',
                              style: context.text.bodyLarge!.copyWith(color: p.textSecondary),
                            ),
                            const SizedBox(height: Space.x6),
                            FilledButton(
                              onPressed: () => context.push(Routes.addSystem),
                              child: const Text('Get started'),
                            ),
                            const SizedBox(height: Space.x1),
                            TextButton(
                              onPressed: () => openPrivacyPolicy(context),
                              child: const Text('Privacy policy'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
