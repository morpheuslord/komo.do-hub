import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/files/tar.dart';

void main() {
  test('Files come out of the archive as they went in', () async {
    final dir = Directory.systemTemp.createTempSync('tar');
    addTearDown(() => dir.deleteSync(recursive: true));
    final large = List.generate(1025, (i) => i % 256);
    File('${dir.path}/a.tar').writeAsBytesSync(
      tarOf({'Dockerfile': utf8.encode('FROM scratch\nCOPY a.bin /\n'), 'a.bin': large, 'empty': const []}),
    );
    final out = Process.runSync('tar', ['-xvf', 'a.tar'], workingDirectory: dir.path);
    expect(out.exitCode, 0, reason: '${out.stderr}');
    expect('${out.stdout}'.trim().split('\n'), ['Dockerfile', 'a.bin', 'empty']);
    expect(File('${dir.path}/Dockerfile').readAsStringSync(), 'FROM scratch\nCOPY a.bin /\n');
    expect(File('${dir.path}/a.bin').readAsBytesSync(), large);
  });

  test('A name that doesn’t fit is said', () {
    expect(() => tarOf({'x' * 101: const []}), throwsFormatException);
  });
}
