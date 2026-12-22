import 'package:flutter/material.dart';

import 'log_source.dart';

export 'log_source.dart';

class LogScreen extends StatelessWidget {
  const LogScreen({super.key, required this.source});

  final LogSource source;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(source.title)));
}
