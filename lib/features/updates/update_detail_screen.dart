import 'package:flutter/material.dart';

class UpdateDetailScreen extends StatelessWidget {
  const UpdateDetailScreen({super.key, required this.id, });

  final String id;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('UpdateDetailScreen')));
}
