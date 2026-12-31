import 'dart:convert';

import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/widgets/status.dart';

/// The filled in parts of a line, with a dot between them.
String dots(Iterable<String?> parts) => parts.where((p) => p != null && p.isNotEmpty).join(' · ');

/// `3 stacks`, `1 stack`.
String many(int n, String one, [String? several]) => n == 1 ? '1 $one' : '${Fmt.count(n)} ${several ?? '${one}s'}';

/// "On" and "Off" for something with a `disable` or an `enabled` flag.
(String, Tone) onOff(J j, {String? disable, String? enable, bool fallback = true}) {
  final on = disable != null
      ? !flag(j, disable)
      : enable != null
      ? flag(j, enable, fallback)
      : fallback;
  return on ? ('On', Tone.success) : ('Off', Tone.idle);
}

/// Proxmox sends a yes as 1, "1" or true.
bool flag(J j, String key, [bool fallback = false]) => switch (j[key]) {
  null => fallback,
  final Object v => v == 1 || v == '1' || v == true || v == 'true' || v == 'yes' || v == 'on',
};

String when(J j, String key) =>
    j.intOrNull(key) == null || j.integer(key) == 0 ? '' : Fmt.dateTime(j.integer(key) * 1000);

String next(J j, String key) => j.intOrNull(key) == null || j.integer(key) == 0 ? '' : Fmt.in_(j.integer(key) * 1000);

/// One line of a text with several.
String first(String text) => text.trim().split('\n').first;

/// ACME plugin data travels as base64.
Map<String, Object?> encodeAcmeData(Map<String, Object?> values) {
  final data = values['data'];
  if (data is! String || data.isEmpty) return values;
  return {...values, 'data': base64Encode(utf8.encode(data.endsWith('\n') ? data : '$data\n'))};
}

String decodeAcmeData(String data) {
  if (data.contains('=') && data.contains('\n')) return data;
  try {
    return utf8.decode(base64Decode(data.replaceAll(RegExp(r'\s'), '')));
  } on FormatException {
    return data;
  }
}

/// Whether [text] has every word, and none of those with a `-` in front.
bool matchesWords(String text, Iterable<String> words) {
  final t = text.toLowerCase();
  return words.every((w) => w.length > 1 && w.startsWith('-') ? !t.contains(w.substring(1)) : t.contains(w));
}
