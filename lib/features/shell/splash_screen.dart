import 'package:flutter/material.dart';

import '../../ui/widgets/surfaces.dart';

/// Shown for the moment it takes to read the saved session.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: KomodoMark(size: 64)));
  }
}
