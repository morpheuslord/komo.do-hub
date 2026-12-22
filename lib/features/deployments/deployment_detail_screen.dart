import 'package:flutter/material.dart';

class DeploymentDetailScreen extends StatelessWidget {
  const DeploymentDetailScreen({super.key, required this.id, });

  final String id;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('DeploymentDetailScreen')));
}
