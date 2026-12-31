import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../ui/terminal/live_terminal.dart';
import '../core/system_client.dart';
import '../state/systems.dart';
import '../ui/pages.dart';
import 'models.dart';

/// A terminal that Portainer passes on: plain bytes both ways. How the size
/// is told differs, so [size] does it.
class PortainerPipe implements TerminalPipe {
  PortainerPipe(this._socket, this._size);

  final WebSocket _socket;
  final void Function(WebSocket socket, int cols, int rows) _size;
  (int, int)? _last;

  @override
  late final Stream<List<int>> output = _socket.map((d) => d is String ? utf8.encode(d) : d as List<int>);

  @override
  void input(String text) {
    if (_socket.readyState == WebSocket.open) _socket.add(text);
  }

  @override
  void resize(int cols, int rows) {
    if (_last == (cols, rows) || cols < 1 || rows < 1) return;
    _last = (cols, rows);
    _size(_socket, cols, rows);
  }

  @override
  Future<void> close() => _socket.close();
}

/// Starts [command] in a container and connects to it.
Future<TerminalPipe> openExec(
  SystemClient client,
  Env env,
  Box box, {
  required List<String> command,
  String user = '',
}) async {
  final made = J.of(
    await client.post(
      env.docker('/containers/${box.id}/exec'),
      query: box.at,
      body: {
        'AttachStdin': true,
        'AttachStdout': true,
        'AttachStderr': true,
        'Tty': true,
        'Env': ['TERM=xterm-256color'],
        'Cmd': command,
        if (user.isNotEmpty) 'User': user,
      },
    ),
  );
  final id = made.str('Id');
  if (id.isEmpty) throw const ProtocolException('Docker didn’t start the command');
  // The pipe closes it.
  // ignore: close_sinks
  final socket = await client.webSocket(
    '/websocket/exec',
    query: {'endpointId': env.id, 'id': id, if (box.node.isNotEmpty) 'nodeName': box.node},
  );
  return PortainerPipe(
    socket,
    (_, cols, rows) => unawaited(
      client
          .post(env.docker('/exec/$id/resize'), query: {'h': rows, 'w': cols, ...box.at})
          // The program can have ended meanwhile.
          .then<void>((_) {}, onError: (_) {}),
    ),
  );
}

/// Connects to what a container runs itself.
Future<TerminalPipe> openAttach(SystemClient client, Env env, Box box) async {
  // The pipe closes it.
  // ignore: close_sinks
  final socket = await client.webSocket(
    '/websocket/attach',
    query: {'endpointId': env.id, 'id': box.id, if (box.node.isNotEmpty) 'nodeName': box.node},
  );
  return PortainerPipe(
    socket,
    (_, cols, rows) => unawaited(
      client
          .post(env.docker('/containers/${box.id}/resize'), query: {'h': rows, 'w': cols, ...box.at})
          .then<void>((_) {}, onError: (_) {}),
    ),
  );
}

/// The best shell there is. Every image with a shell has `sh`.
const bestShell = [
  'sh',
  '-c',
  'if command -v bash >/dev/null 2>&1; then exec bash; elif command -v ash >/dev/null 2>&1; then exec ash; else exec sh; fi',
];

/// A command line as its words, with quotes the way a shell reads them.
List<String> splitCommand(String text) {
  final out = <String>[];
  final word = StringBuffer();
  var inWord = false, quote = '';
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quote == "'") {
      c == "'" ? quote = '' : word.write(c);
    } else if (c == r'\' && i + 1 < text.length && (quote.isEmpty || const {'"', r'\'}.contains(text[i + 1]))) {
      word.write(text[++i]);
      inWord = true;
    } else if (quote == '"') {
      c == '"' ? quote = '' : word.write(c);
    } else if (c == "'" || c == '"') {
      quote = c;
      inWord = true;
    } else if (c.trim().isEmpty) {
      if (inWord) out.add(word.toString());
      word.clear();
      inWord = false;
    } else {
      word.write(c);
      inWord = true;
    }
  }
  if (inWord) out.add(word.toString());
  return out;
}

/// Words as a line that [splitCommand] reads back the same.
String joinCommand(List<String> words) => [
  for (final w in words)
    RegExp(r'^[\w@%+=:,./-]+$').hasMatch(w) ? w : '"${w.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"',
].join(' ');

/// Asks how to connect, then opens a terminal in a container.
Future<void> openConsole(BuildContext context, String system, Env env, Box box, {bool ask = false}) async {
  var command = bestShell, user = '', title = 'Shell';
  if (ask) {
    final how = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _HowDialog(box: box),
    );
    if (how == null || !context.mounted) return;
    user = how.$2;
    if (how.$1.isNotEmpty) {
      command = splitCommand(how.$1);
      title = how.$1;
    }
  }
  final container = ProviderScope.containerOf(context, listen: false);
  await openPage<void>(
    context,
    LiveTerminalScreen(
      title: box.name,
      subtitle: title,
      connect: () async =>
          openExec(await container.read(systemClientProvider(system).future), env, box, command: command, user: user),
      quiet: 'Nothing came yet. An image without a shell can’t open a terminal',
    ),
  );
}

/// Opens what a container runs itself.
Future<void> openAttached(BuildContext context, String system, Env env, Box box) {
  final container = ProviderScope.containerOf(context, listen: false);
  return openPage<void>(
    context,
    LiveTerminalScreen(
      title: box.name,
      subtitle: 'Its own program',
      hint: 'This is the program the container runs. Ctrl C or Ctrl D can end it, and the container with it',
      connect: () async => openAttach(await container.read(systemClientProvider(system).future), env, box),
      quiet: 'The program hasn’t printed anything since you connected',
    ),
  );
}

class _HowDialog extends StatefulWidget {
  const _HowDialog({required this.box});

  final Box box;

  @override
  State<_HowDialog> createState() => _HowDialogState();
}

class _HowDialogState extends State<_HowDialog> {
  final _command = TextEditingController(), _user = TextEditingController();

  /// Commands the image suggests by a label.
  late final _named = {
    for (final e in widget.box.labels.entries)
      if (e.key.startsWith('io.portainer.commands.')) e.key.substring(22): e.value,
  };

  @override
  void dispose() {
    _command.dispose();
    _user.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Open a terminal'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _command,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Command',
              hintText: 'The best shell there is',
              floatingLabelBehavior: FloatingLabelBehavior.always,
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final c in ['bash', 'ash', 'sh', 'powershell', 'cmd'])
                ActionChip(label: Text(c), onPressed: () => _command.text = c),
              for (final e in _named.entries) ActionChip(label: Text(e.key), onPressed: () => _command.text = e.value),
            ],
          ),
          TextField(
            controller: _user,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'User',
              hintText: 'The one the image sets',
              floatingLabelBehavior: FloatingLabelBehavior.always,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      TextButton(
        onPressed: () => Navigator.of(context).pop((_command.text.trim(), _user.text.trim())),
        child: const Text('Open'),
      ),
    ],
  );
}
