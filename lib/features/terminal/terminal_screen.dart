import 'package:flutter/material.dart';

import '../../core/api/sockets.dart';

class TerminalScreen extends StatelessWidget {
  const TerminalScreen({super.key, required this.target});

  final TerminalTarget target;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(target.label)));
}
