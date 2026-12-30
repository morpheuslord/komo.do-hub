import 'dart:convert';

import 'package:flutter/services.dart';

/// A text file the person picked on the phone.
class TextFile {
  const TextFile({required this.name, required this.text});

  final String name;
  final String text;
}

/// Why a picked file can't be used, in words for the person.
class TextFileException implements Exception {
  const TextFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Opens Android's document picker and reads the file chosen there, whole.
///
/// The picker gives the app that one file, so it needs no storage permission.
abstract final class TextFilePicker {
  static const channel = MethodChannel('komodo_hub/text_file');

  /// Far more than any compose file, and little enough to edit on a phone.
  static const maxBytes = 1024 * 1024;

  /// The chosen file, or null when the person went back without choosing.
  /// Throws a [TextFileException] for a file that can't be used.
  static Future<TextFile?> pick() async {
    final Map<String, Object?>? res;
    try {
      res = await channel.invokeMapMethod<String, Object?>('pick', {'maxBytes': maxBytes});
    } on MissingPluginException {
      throw const TextFileException('Opening files works on Android only');
    } on PlatformException catch (e) {
      throw TextFileException(switch (e.code) {
        'no_picker' => 'This phone has no app to pick files with',
        'too_large' => 'That file is larger than 1 MB, too large to edit here',
        _ => 'That file couldn’t be read. Copy it to the phone and try again',
      });
    }
    if (res == null) return null;
    final name = res['name'];
    final bytes = res['bytes'];
    return TextFile(
      name: name is String && name.trim().isNotEmpty ? name.trim() : 'the file',
      text: decodeText(bytes is Uint8List ? bytes : Uint8List(0)),
    );
  }

  /// The text of a UTF-8 file, without a byte order mark and with `\n` line
  /// ends. Refuses anything else rather than lose characters: a file that is
  /// saved to a stack has to be the file that was picked.
  static String decodeText(Uint8List bytes) {
    final String text;
    try {
      // The decoder drops a leading byte order mark itself.
      text = utf8.decode(bytes);
    } on FormatException {
      throw const TextFileException('That isn’t a text file, or it isn’t saved as UTF-8');
    }
    if (text.contains('\u0000')) throw const TextFileException('That isn’t a text file');
    if (text.trim().isEmpty) throw const TextFileException('That file is empty');
    return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }
}
