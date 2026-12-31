import 'dart:convert';

/// Writes JSON as YAML, the way people write manifests.
String toYaml(Object? value) {
  final out = StringBuffer();
  _write(out, value, 0, false);
  final text = out.toString();
  return text.endsWith('\n') ? text : '$text\n';
}

/// Words that YAML reads as something other than text.
final _plain = RegExp(r'^[A-Za-z_/][\w./@+-]*(?::[\w./@+-]+)*(?:[ ][\w./@+(),=-]+)*$');
final _reserved = RegExp(r'^(?:y|n|yes|no|on|off|true|false|null|~|\.inf|\.nan)$', caseSensitive: false);

String _scalar(Object? v) {
  if (v is! String) return jsonEncode(v);
  if (_plain.hasMatch(v) && !_reserved.hasMatch(v)) return v;
  // A JSON string is a double quoted YAML string.
  return jsonEncode(v);
}

/// Whether [v] reads well over several lines and comes back the same.
bool _blocky(String v) =>
    v.contains('\n') &&
    !v.startsWith(RegExp(r'[ \n\t]')) &&
    !v.contains(RegExp('[\\x00-\\x08\\x0b-\\x1f\\x7f\\x85\\u2028\\u2029]')) &&
    !v.contains(RegExp(r'[ \t]\n')) &&
    !v.endsWith('\n\n') &&
    !v.endsWith(' ') &&
    !v.endsWith('\t');

void _write(StringBuffer out, Object? v, int depth, bool inList) {
  final pad = '  ' * depth;
  if (v is Map) {
    if (v.isEmpty) return out.write('{}\n');
    var first = true;
    v.forEach((k, e) {
      // The first key of a list entry stands after its dash.
      if (!(first && inList)) out.write(pad);
      first = false;
      out.write('${_scalar('$k')}:');
      _value(out, e, depth);
    });
  } else if (v is List) {
    if (v.isEmpty) return out.write('[]\n');
    for (final e in v) {
      out.write('$pad-');
      if (e is Map && e.isNotEmpty) {
        out.write(' ');
        _write(out, e, depth + 1, true);
      } else if (e is List && e.isNotEmpty) {
        out.write('\n');
        _write(out, e, depth + 1, false);
      } else {
        _value(out, e, depth);
      }
    }
  } else {
    out.write('${_scalar(v)}\n');
  }
}

void _value(StringBuffer out, Object? e, int depth) {
  if (e is Map && e.isNotEmpty) {
    out.write('\n');
    _write(out, e, depth + 1, false);
  } else if (e is List && e.isNotEmpty) {
    out.write('\n');
    // Lists stay under their key without going further in, like kubectl.
    _write(out, e, depth, false);
  } else if (e is Map) {
    out.write(' {}\n');
  } else if (e is List) {
    out.write(' []\n');
  } else if (e is String && _blocky(e)) {
    out.write(e.endsWith('\n') ? ' |\n' : ' |-\n');
    final lines = (e.endsWith('\n') ? e.substring(0, e.length - 1) : e).split('\n');
    for (final l in lines) {
      out.write(l.isEmpty ? '\n' : '${'  ' * (depth + 1)}$l\n');
    }
  } else {
    out.write(' ${_scalar(e)}\n');
  }
}
