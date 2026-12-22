import 'package:flutter/material.dart';

import '../../core/models/resources.dart';

class ResourceDetailScreen extends StatelessWidget {
  const ResourceDetailScreen({super.key, required this.kind, required this.id});

  final ResourceKind kind;
  final String id;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(kind.singular)));
}
