/// Tolerant reader for JSON maps from the Komodo API.
///
/// Komodo's responses change between versions. Every getter here returns a
/// sensible default instead of throwing when a field is missing or has an
/// unexpected type, so one odd field never breaks a whole screen.
extension type const J(Map<String, dynamic> raw) {
  static J of(Object? value) {
    if (value is Map<String, dynamic>) return J(value);
    if (value is Map) return J(value.map((k, v) => MapEntry('$k', v)));
    return const J(<String, dynamic>{});
  }

  bool has(String key) => raw.containsKey(key) && raw[key] != null;

  Object? operator [](String key) => raw[key];

  String str(String key, [String fallback = '']) {
    final v = raw[key];
    if (v == null) return fallback;
    if (v is String) return v;
    if (v is num || v is bool) return '$v';
    return fallback;
  }

  String? strOrNull(String key) {
    final v = raw[key];
    if (v is String && v.isNotEmpty) return v;
    if (v is num) return '$v';
    return null;
  }

  int integer(String key, [int fallback = 0]) {
    final v = raw[key];
    if (v is int) return v;
    if (v is num) return v.isFinite ? v.toInt() : fallback;
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  int? intOrNull(String key) {
    final v = raw[key];
    if (v is int) return v;
    if (v is num) return v.isFinite ? v.toInt() : null;
    if (v is String) return int.tryParse(v);
    return null;
  }

  /// Infinity and NaN, which JSON can carry as `1e400` or the string
  /// `"NaN"`, read as missing: no screen can draw them.
  double number(String key, [double fallback = 0]) => numberOrNull(key) ?? fallback;

  double? numberOrNull(String key) {
    final v = raw[key];
    final d = v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
    return d != null && d.isFinite ? d : null;
  }

  bool boolean(String key, [bool fallback = false]) {
    final v = raw[key];
    if (v is bool) return v;
    if (v is String) return v == 'true';
    return fallback;
  }

  J obj(String key) => J.of(raw[key]);

  List<J> objs(String key) {
    final v = raw[key];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is Map) J.of(e),
    ];
  }

  List<String> strs(String key) {
    final v = raw[key];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e != null) '$e',
    ];
  }

  Map<String, String> strMap(String key) {
    final v = raw[key];
    if (v is! Map) return const {};
    return {for (final e in v.entries) '${e.key}': '${e.value}'};
  }

  /// Reads a Mongo id, which Komodo sends as `{"$oid": "..."}` or a string.
  String oid([String key = '_id']) {
    final v = raw[key];
    if (v is String) return v;
    if (v is Map) return '${v[r'$oid'] ?? ''}';
    return '';
  }
}

/// Reads a list response into [J] items.
List<J> jList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final e in value)
      if (e is Map) J.of(e),
  ];
}
