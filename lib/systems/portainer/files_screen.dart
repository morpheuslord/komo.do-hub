import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../state/actions.dart';
import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/code_editor.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart' show pickChoicesFrom;
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../state/system_data.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import '../ui/transfer.dart';
import 'models.dart';

/// The files of a volume, or of the whole host, through the agent there.
class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({
    super.key,
    required this.system,
    required this.env,
    required this.title,
    this.volume,
    this.root = '/',
    this.at = const {},
  });

  final String system;
  final Env env;
  final String title;

  /// Null for the host.
  final String? volume;

  /// Where it starts and can't be left.
  final String root;
  final Map<String, Object?> at;

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  late String _path = widget.root;

  /// Files larger than this open slowly as text.
  static const _editable = 512 * 1024;

  String get _base => widget.env.docker('/v2/browse');
  Map<String, Object?> get _where => {if (widget.volume != null) 'volumeID': widget.volume, ...widget.at};
  Map<String, Object?> get _query => {'path': _path, ..._where};
  String _in(String name) => _path.endsWith('/') ? '$_path$name' : '$_path/$name';
  bool get _top => _path == widget.root;

  void _up() {
    final cut = _path.lastIndexOf('/');
    final parent = cut <= 0 ? '/' : _path.substring(0, cut);
    setState(() => _path = parent.length < widget.root.length ? widget.root : parent);
  }

  @override
  Widget build(BuildContext context) {
    final value = watchGet(ref, widget.system, '$_base/ls', _query);
    Future<void> refresh() => refreshGet(ref, widget.system, '$_base/ls', _query);
    return PopScope(
      canPop: _top,
      onPopInvokedWithResult: (did, _) {
        if (!did) _up();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_top ? widget.title : _path.split('/').last, overflow: TextOverflow.ellipsis),
          bottom: _top
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(28),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(Space.x4, 0, Space.x4, Space.x2),
                      child: Text(_path, style: monoStyle(context, size: 12), overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ),
        ),
        floatingActionButton: CreateButton(label: 'Upload', onPressed: _upload),
        body: SystemBody(
          system: widget.system,
          value: value,
          onRetry: refresh,
          builder: (context, data) {
            final all = jList(data)
              ..sort((a, b) {
                final dirs = (a.boolean('Dir') ? 0 : 1) - (b.boolean('Dir') ? 0 : 1);
                return dirs != 0 ? dirs : a.str('Name').toLowerCase().compareTo(b.str('Name').toLowerCase());
              });
            return RefreshIndicator(
              onRefresh: refresh,
              child: ListView(
                padding: pagePadding,
                children: [
                  if (all.isEmpty) const NothingHere('This folder is empty'),
                  if (all.isNotEmpty)
                    LinkPanel([
                      for (final f in all)
                        LinkRow(
                          f.boolean('Dir') ? Ic.folder : Ic.file,
                          f.str('Name'),
                          () => f.boolean('Dir') ? setState(() => _path = _in(f.str('Name'))) : _file(f),
                          subtitle: dots([
                            if (!f.boolean('Dir')) Fmt.bytes(f.number('Size')),
                            Fmt.dateTime(f.integer('ModTime') * 1000),
                          ]),
                        ),
                    ]),
                  if (!_top)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.x3),
                      child: Center(
                        child: TextButton.icon(
                          onPressed: _deleteFolder,
                          icon: const Icon(Ic.trash2, size: 16),
                          label: const Text('Delete this folder'),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _file(J f) async {
    final name = f.str('Name'), path = _in(name);
    final what = await pickChoicesFrom(context, name, {
      if (f.number('Size') <= _editable) 'edit': 'Open as text',
      'save': 'Save to this phone',
      'rename': 'Rename or move',
      'delete': 'Delete',
    });
    if (what == null || !mounted) return;
    switch (what) {
      case 'edit':
        await openPage<void>(
          context,
          _TextScreen(system: widget.system, base: _base, path: path, where: _where, size: f.integer('Size')),
        );
      case 'save':
        await downloadTo(
          context,
          system: widget.system,
          path: '$_base/get',
          name: name,
          query: {'path': path, ..._where},
        );
      case 'rename':
        final to = await askText(context, title: 'Rename $name', initial: path, action: 'Rename');
        if (to == null || to.isEmpty || to == path || !mounted) return;
        await runCall(
          context,
          system: widget.system,
          verb: 'PUT',
          path: '$_base/rename',
          values: {
            'CurrentFilePath': path,
            'NewFilePath': to,
            for (final e in _where.entries) _asQuery(e.key): e.value,
          },
          label: 'Rename $name',
          done: 'Renamed',
        );
      case 'delete':
        await _delete(path, name, 'The file is deleted for good');
    }
  }

  /// The volume belongs into the address of every call, whatever its verb.
  static String _asQuery(String key) => key.startsWith('@') ? key : '@?$key';

  Future<void> _deleteFolder() async {
    final path = _path, name = path.split('/').last;
    if (await _delete(path, name, 'The folder is deleted for good, with everything in it') && mounted) _up();
  }

  Future<bool> _delete(String path, String name, String what) => runCall(
    context,
    system: widget.system,
    verb: 'DELETE',
    path: '$_base/delete',
    values: {'path': path, ..._where},
    label: 'Delete $name',
    confirm: what,
    confirmLabel: 'Delete',
    destructive: true,
    typeToConfirm: name,
    done: '$name deleted',
  );

  Future<void> _upload() async {
    final file = await pickFile(context);
    if (file == null || !mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final path = _path;
    final ok = await showTransfer(
      context,
      title: 'Sending ${file.name}',
      run: (report) async {
        final client = await container.read(systemClientProvider(widget.system).future);
        await client.upload(
          '$_base/put',
          query: _where,
          fields: {'Path': path},
          fileField: 'file',
          name: file.name,
          length: file.size,
          read: file.read,
          sent: (n) => report(n, file.size),
        );
      },
    );
    container.invalidate(systemQueryProvider);
    if (ok) showAppMessage('${file.name} is there');
  }
}

/// A small text file, read whole and written back whole.
class _TextScreen extends ConsumerStatefulWidget {
  const _TextScreen({
    required this.system,
    required this.base,
    required this.path,
    required this.where,
    required this.size,
  });

  final String system;
  final String base;
  final String path;
  final Map<String, Object?> where;
  final int size;

  @override
  ConsumerState<_TextScreen> createState() => _TextScreenState();
}

class _TextScreenState extends ConsumerState<_TextScreen> {
  final _text = TextEditingController();
  String? _saved;
  Object? _error;
  bool _busy = false, _binary = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final bytes = await client.getBytes('${widget.base}/get', query: {'path': widget.path, ...widget.where});
      String? text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        text = null;
      }
      if (!mounted) return;
      setState(() {
        _binary = text == null || text.contains('\u0000');
        _saved = _text.text = _binary ? '' : text!;
      });
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final cut = widget.path.lastIndexOf('/'), text = _text.text;
    final name = widget.path.substring(cut + 1);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      await client.sendForm(
        '${widget.base}/put',
        {'Path': cut <= 0 ? '/' : widget.path.substring(0, cut)},
        files: {'file': (name, utf8.encode(text))},
        query: widget.where,
      );
      if (!mounted) return;
      setState(() => _saved = text);
      showMessage(context, 'Saved $name');
    } on SystemException catch (e) {
      if (mounted) showMessage(context, 'Not saved: ${e.message}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => UnsavedChangesGuard(
    dirty: _saved != null && _text.text != _saved,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.path.split('/').last, overflow: TextOverflow.ellipsis)),
      body: _error != null
          ? SystemError(system: widget.system, error: _error!, onRetry: _load)
          : _saved == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
          : _binary
          ? const NothingHere('Not a text file', message: 'Save it to the phone to open it with another app')
          : ListView(
              padding: pagePadding,
              children: [
                CodeEditor(
                  inset: false,
                  controller: _text,
                  onChanged: (_) => setState(() {}),
                  semanticLabel: widget.path,
                ),
              ],
            ),
      bottomNavigationBar: _saved == null || _binary
          ? null
          : EditorBar(
              dirty: _text.text != _saved,
              busy: _busy,
              primaryLabel: 'Save',
              onPrimary: _text.text == _saved ? null : _save,
            ),
    ),
  );
}
