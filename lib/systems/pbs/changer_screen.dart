import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'models.dart';

/// The slots of a tape library, with the tape in each and what can be moved.
class ChangerScreen extends ConsumerWidget {
  const ChangerScreen({super.key, required this.system, required this.name});

  final String system;
  final String name;

  static const _titles = [('drive', 'Drives'), ('slot', 'Slots'), ('import-export', 'To put in and take out')];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/tape/changer/${Uri.encodeComponent(name)}/status', query = const {'cache': 1};
    final value = watchGet(ref, system, path, query);
    final drives = [
      for (final d in jList(watchGet(ref, system, '/tape/drive', {'changer': name}).value)) d,
    ];
    final media = {
      for (final m in jList(watchGet(ref, system, '/tape/media/list', const {'update-status': 0}).value))
        m.str('label-text'): m,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          IconButton(
            tooltip: 'Look again',
            icon: const Icon(Ic.refreshCw, size: 18),
            onPressed: () => refreshGet(ref, system, path, query),
          ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, query),
        builder: (context, data) {
          final all = jList(data);
          if (all.isEmpty) return const EmptyState(icon: Ic.blocks, title: 'No slots');
          final free = [
            for (final j in all)
              if (j.str('entry-kind') != 'drive' && j.str('label-text').isEmpty && !_full(j))
                '${j.integer('entry-id')}',
          ];
          return ListView(
            padding: pagePadding,
            children: [
              for (final (kind, title) in _titles)
                if (all.where((j) => j.str('entry-kind') == kind).toList() case final rows when rows.isNotEmpty) ...[
                  PageHeader(title),
                  LinkPanel([
                    for (final j in rows)
                      LinkRow(
                        _full(j) ? Ic.cassetteTape : Ic.square,
                        kind == 'drive' ? _driveName(drives, j) : 'Slot ${j.integer('entry-id')}',
                        !_full(j) ? null : () => _act(context, j, drives, free),
                        subtitle: dots([
                          j.str('label-text', _full(j) ? 'A tape without a barcode' : 'Empty'),
                          media[j.str('label-text')]?.str('pool') ?? '',
                          media[j.str('label-text')]?.str('media-set-name') ?? '',
                        ]),
                      ),
                  ]),
                ],
              const SizedBox(height: Space.x4),
              Text('Tap a tape to load, unload or move it', style: context.text.bodySmall),
            ],
          );
        },
      ),
    );
  }

  static bool _full(J j) => j.str('label-text').isNotEmpty || j.has('loaded-slot') || j.has('label-text');

  static String _driveName(List<J> drives, J j) =>
      drives.where((d) => d.integer('changer-drivenum') == j.integer('entry-id')).firstOrNull?.str('name') ??
      'Drive ${j.integer('entry-id')}';

  Future<void> _act(BuildContext context, J j, List<J> drives, List<String> free) async {
    final slot = '${j.integer('entry-id')}', label = j.str('label-text'), inDrive = j.str('entry-kind') == 'drive';
    final pick = await pickChoicesFrom(context, label.isEmpty ? 'This tape' : label, {
      if (inDrive)
        'unload': 'Put it back into its slot'
      else
        for (final d in drives) 'load:${d.str('name')}': 'Load into ${d.str('name')}',
      if (!inDrive && free.isNotEmpty) 'move': 'Move to another slot',
    });
    if (pick == null || !context.mounted) return;
    if (pick == 'unload') {
      final drive = _driveName(drives, j);
      await runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/tape/drive/${Uri.encodeComponent(drive)}/unload',
        label: 'Unload $drive',
      );
    } else if (pick.startsWith('load:')) {
      final drive = Uri.encodeComponent(pick.substring(5));
      await runCall(
        context,
        system: system,
        verb: 'POST',
        path: label.isEmpty ? '/tape/drive/$drive/load-slot' : '/tape/drive/$drive/load-media',
        values: label.isEmpty ? {'source-slot': slot} : {'label-text': label},
        label: 'Load the tape',
      );
    } else {
      final to = await pickChoicesFrom(context, 'To which slot?', {for (final f in free) f: 'Slot $f'});
      if (to == null || !context.mounted) return;
      await runCall(
        context,
        system: system,
        verb: 'POST',
        path: '/tape/changer/${Uri.encodeComponent(name)}/transfer',
        values: {'from': slot, 'to': to},
        label: 'Move the tape',
        confirm: 'From slot $slot to slot $to. The arm can take a few minutes',
      );
    }
  }
}

/// What was written to one set of tapes.
class TapeContentScreen extends ConsumerWidget {
  const TapeContentScreen({super.key, required this.system, required this.set});

  final String system;
  final J set;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = {'media-set': set.str('media-set-uuid')};
    return Scaffold(
      appBar: AppBar(title: Text(set.str('media-set-name'))),
      body: SystemBody(
        system: system,
        value: watchGet(ref, system, '/tape/media/content', query),
        onRetry: () => refreshGet(ref, system, '/tape/media/content', query),
        builder: (context, data) {
          final rows = jList(data)..sort((a, b) => b.integer('backup-time') - a.integer('backup-time'));
          if (rows.isEmpty) return const EmptyState(icon: Ic.archive, title: 'Nothing on it');
          return ListView.builder(
            padding: pagePadding,
            itemCount: rows.length,
            itemBuilder: (context, i) {
              final j = rows[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: Space.x2),
                child: Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(j.str('snapshot'), style: monoStyle(context, size: 13)),
                      Text(
                        dots([
                          j.str('store'),
                          typeWord(j.str('backup-type')),
                          Fmt.dateTime(j.integer('backup-time') * 1000),
                          'tape ${j.str('label-text')}',
                        ]),
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
