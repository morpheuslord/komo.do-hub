import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/logs/log_source.dart';
import '../state/systems.dart';

/// The log of a container, a service or a task as Docker keeps it.
class DockerLog extends LogSource {
  const DockerLog({required this.system, required this.path, required this.title, this.query = const {}, this.tty});

  final String system;

  /// Up to `/logs`.
  final String path;
  @override
  final String title;
  final Map<String, Object?> query;

  /// Whether it runs in a terminal: then the output comes as it is, and
  /// otherwise in packets that say where each part was written.
  final bool? tty;

  @override
  bool get dates => true;

  @override
  Future<LogText> read(
    WidgetRef ref,
    int tail, {
    bool timestamps = false,
    List<String> terms = const [],
    Duration? since,
  }) async {
    final client = await ref.read(systemClientProvider(system).future);
    final bytes = await client.getBytes(
      path,
      query: {
        'stdout': 1,
        'stderr': 1,
        'tail': tail,
        'timestamps': timestamps ? 1 : 0,
        if (since != null) 'since': DateTime.now().subtract(since).millisecondsSinceEpoch ~/ 1000,
        ...query,
      },
    );
    return tty ?? !looksPacked(bytes) ? [(utf8.decode(bytes, allowMalformed: true), false)] : unpackLog(bytes);
  }
}

/// Whether [bytes] starts like one of Docker's packets.
bool looksPacked(Uint8List bytes) =>
    bytes.length >= 8 && bytes[0] <= 2 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 0;

/// Splits Docker's packets, each with 8 bytes in front: where it was written
/// to and how long it is.
LogText unpackLog(Uint8List bytes) {
  final out = <(String, bool)>[];
  final view = ByteData.sublistView(bytes);
  var part = BytesBuilder(copy: false), error = false;
  void flush() {
    if (part.isNotEmpty) out.add((utf8.decode(part.takeBytes(), allowMalformed: true), error));
  }

  var at = 0;
  while (at + 8 <= bytes.length) {
    final length = view.getUint32(at + 4);
    final from = at + 8, to = from + length > bytes.length ? bytes.length : from + length;
    if ((bytes[at] == 2) != error) {
      flush();
      error = !error;
    }
    part.add(Uint8List.sublistView(bytes, from, to));
    at = to;
  }
  flush();
  return out;
}
