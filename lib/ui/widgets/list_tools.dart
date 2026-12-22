import 'package:flutter/material.dart';

import '../../core/models/resources.dart';
import '../icons.dart';
import '../theme/tokens.dart';
import 'surfaces.dart';

/// A search field above a list that filters it as the person types.
class ListFilterField extends StatelessWidget {
  const ListFilterField({super.key, required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x1),
      child: TextField(
        onChanged: onChanged,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Ic.search, size: 18),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: Space.x3),
        ),
      ),
    );
  }
}

/// Keeps the items whose name, tags, server or state contain every word of
/// [filter].
List<ResourceItem> filterItems(List<ResourceItem> items, String filter) {
  final words = filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return items;
  return items.where((r) {
    final hay = [r.name, r.state, r.serverName ?? '', ...r.tags, r.repo].join(' ').toLowerCase();
    return words.every(hay.contains);
  }).toList();
}

class NoMatches extends StatelessWidget {
  const NoMatches({super.key});

  @override
  Widget build(BuildContext context) =>
      const EmptyState(icon: Ic.searchX, title: 'Nothing matches', message: 'Try fewer or other words');
}
