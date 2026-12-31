import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/files/device_files.dart';
import '../../core/files/text_file.dart';
import '../../core/util/format.dart';
import '../../state/actions.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../core/system_client.dart';
import '../state/systems.dart';

/// A file on its way to or from a server, with a bar while it moves. Stays
/// up until it is done, since leaving would cut it off.
Future<bool> showTransfer(
  BuildContext context, {
  required String title,
  required Future<void> Function(void Function(int done, int? all) report) run,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TransferDialog(title: title, run: run),
    ) ??
    false;

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({required this.title, required this.run});
  final String title;
  final Future<void> Function(void Function(int done, int? all) report) run;

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  int _done = 0;
  int? _all;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      await widget.run((done, all) {
        if (!mounted) return;
        setState(() {
          _done = done;
          _all = all;
        });
      });
      if (mounted) Navigator.of(context).pop(true);
    } on TextFileException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _error != null,
    child: AlertDialog(
      title: Text(widget.title),
      content: _error != null
          ? Text(_error!)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: _all == null || _all == 0 ? null : (_done / _all!).clamp(0, 1)),
                const SizedBox(height: Space.x3),
                Text(
                  _all == null ? Fmt.bytes(_done) : '${Fmt.bytes(_done)} of ${Fmt.bytes(_all)}',
                  style: monoStyle(context, size: 12.5),
                ),
                if (_all != null && _done >= _all!)
                  Text('The server puts it in place now', style: context.text.bodySmall),
              ],
            ),
      actions: [
        if (_error != null) TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Close')),
      ],
    ),
  );
}

/// Saves the answer of a GET as a file on the phone.
Future<void> downloadTo(
  BuildContext context, {
  required String system,
  required String path,
  required String name,
  Map<String, Object?> query = const {},
  String method = 'GET',
  Object? body,
  Map<String, String> headers = const {},
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  String? saved;
  final ok = await showTransfer(
    context,
    title: 'Saving $name',
    run: (report) async {
      final client = await container.read(systemClientProvider(system).future);
      saved = await DeviceFiles.save(
        name,
        await _startStream(client, method, path, query, body, headers),
        written: (n) => report(n, null),
      );
    },
  );
  if (ok && saved != null) showAppMessage('Saved $saved');
}

/// Proxmox starts a small helper machine to look into a backup, and answers
/// 503 until that is up.
Future<Stream<List<int>>> _startStream(
  SystemClient client,
  String method,
  String path,
  Map<String, Object?> query,
  Object? body,
  Map<String, String> headers,
) async {
  for (var i = 0; ; i++) {
    try {
      return await client.stream(method, path, query: query, body: body, headers: headers);
    } on ServerException catch (e) {
      if (e.status != 503 || i >= 10) rethrow;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}

/// Picks a file on the phone, or says why that failed.
Future<PickedFile?> pickFile(BuildContext context) async {
  try {
    return await DeviceFiles.pick();
  } on TextFileException catch (e) {
    if (context.mounted) showMessage(context, e.message);
    return null;
  }
}
