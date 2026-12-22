import 'package:flutter/material.dart';

class StackDetailScreen extends StatelessWidget {
  const StackDetailScreen({super.key, required this.id, });

  final String id;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('StackDetailScreen')));
}
