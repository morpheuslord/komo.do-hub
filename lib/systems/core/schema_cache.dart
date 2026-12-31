import 'dart:io';

/// Where API descriptions are kept between starts.
///
/// A server writes its own, and every form for it is made from that. So each
/// connection has one of its own, and one server can't change the forms of
/// another. They go with the connection.
abstract final class SchemaCache {
  static Directory folder = Directory.systemTemp;

  static String _start(String system) => 'api-${system.replaceAll(RegExp('[^0-9A-Za-z_-]'), '_')}-';

  /// The file for the description of [system] in [version].
  static File file(String system, String version) =>
      File('${folder.path}/${_start(system)}${version.replaceAll(RegExp('[^0-9A-Za-z.-]'), '_')}.json');

  /// Removes what is kept of [system], or of every one. [keep] stays.
  static void forget({String? system, File? keep}) {
    final start = system == null ? 'api-' : _start(system);
    try {
      for (final f in folder.listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last;
        if (name.startsWith(start) && (keep == null || name != keep.uri.pathSegments.last)) f.deleteSync();
      }
    } on FileSystemException {
      // Android empties the folder when it needs the room.
    }
  }
}
