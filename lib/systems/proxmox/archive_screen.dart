import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import '../ui/transfer.dart';
import 'words.dart';

/// Looks into a backup and saves single files or folders to the phone.
class ArchiveScreen extends ConsumerStatefulWidget {
  const ArchiveScreen({
    super.key,
    required this.system,
    required this.list,
    required this.download,
    required this.query,
    this.title = 'Files in the backup',
  });

  final String system;

  /// The path that lists a folder, and the one that sends a file. Both take
  /// [query] and `filepath`.
  final String list;
  final String download;
  final Map<String, Object?> query;
  final String title;

  @override
  ConsumerState<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends ConsumerState<ArchiveScreen> {
  /// Each folder that is open, as its path for the server and its name.
  final _trail = <(String, String)>[('/', '')];
  List<J>? _rows;
  Object? _error;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final ask = ++_asked;
    setState(() {
      _rows = null;
      _error = null;
    });
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      dynamic got;
      for (var i = 0; ; i++) {
        try {
          got = await client.send(
            'GET',
            widget.list,
            query: {...widget.query, 'filepath': _trail.last.$1},
            timeout: const Duration(seconds: 60),
          );
          break;
        } on ServerException catch (e) {
          // A small machine starts to read the backup.
          if (e.status != 503 || i >= 10) rethrow;
          await Future<void>.delayed(const Duration(seconds: 2));
          if (!mounted || ask != _asked) return;
        }
      }
      if (!mounted || ask != _asked) return;
      setState(
        () => _rows = jList(got)
          ..sort((a, b) {
            final x = _isFolder(a), y = _isFolder(b);
            return x != y ? (x ? -1 : 1) : a.str('text').compareTo(b.str('text'));
          }),
      );
    } on SystemException catch (e) {
      if (mounted && ask == _asked) setState(() => _error = e);
    }
  }

  /// Proxmox VE says it as a number, Backup Server as a bool.
  static bool _isFolder(J r) => !flag(r, 'leaf', true);

  void _up() {
    _trail.removeLast();
    unawaited(_load());
  }

  Future<void> _save(J row) {
    final folder = _isFolder(row);
    return downloadTo(
      context,
      system: widget.system,
      path: widget.download,
      name: folder ? '${row.str('text')}.zip' : row.str('text'),
      query: {...widget.query, 'filepath': row.str('filepath')},
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, rows = _rows;
    return PopScope(
      canPop: _trail.length == 1,
      onPopInvokedWithResult: (did, _) {
        if (!did) _up();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_trail.length == 1 ? widget.title : _trail.last.$2)),
        body: _error != null
            ? SystemError(system: widget.system, error: _error!, onRetry: _load)
            : rows == null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(strokeWidth: 1.5),
                    const SizedBox(height: Space.x4),
                    Text('Opening the backup', style: context.text.bodySmall),
                  ],
                ),
              )
            : rows.isEmpty
            ? const EmptyState(icon: Ic.folderOpen, title: 'Empty')
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: Space.x12),
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final r = rows[i], folder = _isFolder(r);
                  return ListTile(
                    contentPadding: const EdgeInsets.only(left: Space.x4, right: Space.x2),
                    leading: Icon(folder ? Ic.folder : Ic.file, size: 18, color: p.textSecondary),
                    minLeadingWidth: 18,
                    title: Text(r.str('text'), style: monoStyle(context, size: 13)),
                    subtitle: folder && r.integer('size') == 0
                        ? null
                        : Text(dots([Fmt.bytes(r.number('size')), when(r, 'mtime')]), style: context.text.bodySmall),
                    trailing: r.str('type') == 'v'
                        ? null
                        : IconButton(
                            tooltip: 'Save to the phone',
                            icon: const Icon(Ic.download, size: 18),
                            onPressed: () => unawaited(_save(r)),
                          ),
                    onTap: !folder
                        ? () => unawaited(_save(r))
                        : () {
                            _trail.add((r.str('filepath'), r.str('text')));
                            unawaited(_load());
                          },
                  );
                },
              ),
      ),
    );
  }
}
