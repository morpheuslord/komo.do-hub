import 'package:flutter/material.dart';

class ContainerDetailScreen extends StatelessWidget {
  const ContainerDetailScreen({super.key, required this.serverId, required this.name, });

  final String serverId;
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('ContainerDetailScreen')));
}
