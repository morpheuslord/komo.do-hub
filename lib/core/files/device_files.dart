import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'text_file.dart';

/// A file the person picked, read in pieces.
class PickedFile {
  const PickedFile._(this._handle, this.name, this.size);

  final int _handle;
  final String name;

  /// Null when the phone doesn't know, like for some online files.
  final int? size;

  /// The whole file from its start. It can be read once.
  Stream<List<int>> read() async* {
    try {
      while (true) {
        final piece = await DeviceFiles.channel.invokeMethod<Uint8List>('read', {
          'handle': _handle,
          'bytes': DeviceFiles.pieceBytes,
        });
        if (piece == null) return;
        yield piece;
      }
    } on PlatformException {
      throw const TextFileException('The file couldn’t be read to its end');
    } finally {
      await close();
    }
  }

  Future<void> close() async {
    try {
      await DeviceFiles.channel.invokeMethod<void>('close', {'handle': _handle});
    } on PlatformException {
      // It is closed when the app ends.
    }
  }
}

/// Files of any size on the phone, through Android's own document picker.
/// The picker gives the app the one file or place, so it needs no storage
/// permission.
abstract final class DeviceFiles {
  static const channel = MethodChannel('app/file_streams');
  static const pieceBytes = 512 * 1024;

  /// The chosen file, or null when the person went back.
  static Future<PickedFile?> pick() async {
    final res = await _ask('pick', null);
    if (res == null) return null;
    return PickedFile._(res['handle']! as int, '${res['name'] ?? 'file'}', (res['size'] as num?)?.toInt());
  }

  /// Asks where to save a file called [name] and writes [data] there.
  /// Returns the name it got, or null when the person went back.
  static Future<String?> save(String name, Stream<List<int>> data, {void Function(int bytes)? written}) async {
    final res = await _ask('create', {'name': name});
    if (res == null) return null;
    final handle = res['handle']! as int;
    var done = 0;
    try {
      await for (final chunk in data) {
        final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        for (var at = 0; at < bytes.length; at += pieceBytes) {
          await channel.invokeMethod<void>('write', {
            'handle': handle,
            'bytes': Uint8List.sublistView(bytes, at, math.min(at + pieceBytes, bytes.length)),
          });
        }
        done += bytes.length;
        written?.call(done);
      }
    } on PlatformException {
      throw const TextFileException('The file couldn’t be written. Is the phone full?');
    } finally {
      await channel.invokeMethod<void>('close', {'handle': handle}).onError<PlatformException>((_, _) {});
    }
    return '${res['name'] ?? name}';
  }

  static Future<Map<String, Object?>?> _ask(String method, Map<String, Object?>? args) async {
    try {
      return await channel.invokeMapMethod<String, Object?>(method, args);
    } on MissingPluginException {
      throw const TextFileException('Opening files works on Android only');
    } on PlatformException catch (e) {
      throw TextFileException(
        e.code == 'no_picker' ? 'This phone has no app to pick files with' : 'That file couldn’t be opened',
      );
    }
  }
}
