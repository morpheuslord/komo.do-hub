import 'dart:convert';
import 'dart:typed_data';

/// Puts small files into a tar archive, which is how Docker takes what a
/// build needs. Every one is a plain file that anyone may read.
Uint8List tarOf(Map<String, List<int>> files) {
  final out = BytesBuilder();
  for (final e in files.entries) {
    final name = utf8.encode(e.key);
    if (name.length > 100) throw FormatException('The name “${e.key}” is too long for the archive');
    final head = Uint8List(512);
    void put(int at, List<int> bytes) => head.setRange(at, at + bytes.length, bytes);
    void number(int at, int width, int value) => put(at, ascii.encode(value.toRadixString(8).padLeft(width - 1, '0')));
    put(0, name);
    number(100, 8, 0x1a4); // rw-r--r--
    number(108, 8, 0);
    number(116, 8, 0);
    number(124, 12, e.value.length);
    number(136, 12, 0);
    head[156] = 0x30;
    put(257, ascii.encode('ustar\u000000'));
    // The sum counts its own place as spaces.
    head.fillRange(148, 156, 0x20);
    number(148, 7, head.fold(0, (a, b) => a + b));
    head[154] = 0;
    out
      ..add(head)
      ..add(e.value)
      ..add(Uint8List((512 - e.value.length % 512) % 512));
  }
  out.add(Uint8List(1024));
  return out.takeBytes();
}
