import 'komodo_client.dart';
import 'sockets.dart';

/// A terminal that already runs on a Komodo server (Periphery keeps them).
class RemoteTerminal {
  const RemoteTerminal({required this.name, required this.command, this.createdAt});

  factory RemoteTerminal.fromJson(Map<String, dynamic> j) => RemoteTerminal(
    name: j['name'] as String? ?? '',
    command: j['command'] as String? ?? '',
    createdAt: switch (j['created_at']) {
      final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
      _ => null,
    },
  );

  final String name;
  final String command;
  final DateTime? createdAt;
}

/// Terminal names the app lets a person pick: short, and nothing that needs
/// quoting in a query or a shell.
final terminalNamePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');

/// The first of `term`, `term-2`, `term-3`... that isn't taken.
String freeTerminalName(Iterable<String> taken) {
  final used = taken.toSet();
  if (!used.contains('term')) return 'term';
  for (var i = 2; ; i++) {
    final name = 'term-$i';
    if (!used.contains(name)) return name;
  }
}

extension Terminals on KomodoClient {
  /// The terminals open on [target]'s server for that target.
  Future<List<RemoteTerminal>> listTerminals(TerminalTarget target) async {
    final res = await read('ListTerminals', {'target': target.toJson()});
    return [
      if (res is List)
        for (final e in res)
          if (e is Map) RemoteTerminal.fromJson(e.cast<String, dynamic>()),
    ];
  }

  /// Creates a terminal on [target]. An empty [command] leaves it to the
  /// server's default shell. Never replaces one that already exists.
  Future<RemoteTerminal> createTerminal(TerminalTarget target, {required String name, String? command}) async {
    final res = await write('CreateTerminal', {
      'name': name,
      'target': target.toJson(),
      if (command != null && command.trim().isNotEmpty) 'command': command.trim(),
    });
    return res is Map
        ? RemoteTerminal.fromJson(res.cast<String, dynamic>())
        : RemoteTerminal(name: name, command: command ?? '');
  }
}
