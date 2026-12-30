import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/files/text_file.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));
  Matcher refused(String words) =>
      throwsA(isA<TextFileException>().having((e) => e.message, 'message', contains(words)));

  void answer(Future<Object?> Function(MethodCall call)? handler) => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(TextFilePicker.channel, handler);

  tearDown(() => answer(null));

  test('a file comes back whole, with plain line ends and no byte order mark', () {
    expect(TextFilePicker.decodeText(bytes('a: ü\nb: 🚀\n')), 'a: ü\nb: 🚀\n');
    expect(TextFilePicker.decodeText(bytes('a\r\nb\rc')), 'a\nb\nc');
    expect(TextFilePicker.decodeText(Uint8List.fromList([0xEF, 0xBB, 0xBF, 0x61])), 'a');
    final long = [for (var i = 0; i < 20000; i++) 'KEY_$i=value'].join('\n');
    expect(TextFilePicker.decodeText(bytes(long)), long);
  });

  test('what isn’t text is refused, not repaired', () {
    expect(() => TextFilePicker.decodeText(Uint8List.fromList([0xFF, 0xFE, 0x61, 0x00])), refused('UTF-8'));
    expect(() => TextFilePicker.decodeText(bytes('PK\u0000zip')), refused('isn’t a text file'));
    expect(() => TextFilePicker.decodeText(bytes(' \n\n')), refused('empty'));
  });

  test('picking gives the name and text, or null when nothing was chosen', () async {
    answer((c) async {
      expect(c.method, 'pick');
      expect(c.arguments, {'maxBytes': TextFilePicker.maxBytes});
      return {'name': 'compose.yaml', 'bytes': bytes('services:\n')};
    });
    final file = (await TextFilePicker.pick())!;
    expect((file.name, file.text), ('compose.yaml', 'services:\n'));

    answer((_) async => null);
    expect(await TextFilePicker.pick(), isNull);
  });

  test('a file that can’t be read says why', () async {
    for (final (code, words) in [('too_large', '1 MB'), ('no_picker', 'no app'), ('unreadable', 'couldn’t be read')]) {
      answer((_) async => throw PlatformException(code: code));
      await expectLater(TextFilePicker.pick(), refused(words));
    }
  });
}
