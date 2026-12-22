import 'package:flutter/material.dart';

import '../../core/models/resources.dart';

class ResourceListScreen extends StatelessWidget {
  const ResourceListScreen({super.key, required this.kind});

  final ResourceKind kind;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(kind.plural)));
}
