import 'dart:convert';

import '../../core/util/format.dart';
import '../../core/util/redact.dart';
import '../forms/field_spec.dart';

/// A value of an API answer in words: sizes, times and yes or no where the
/// name or the API's description says that it is one.
String showValue(String key, Object? value, [FieldSpec? spec]) {
  if (value == null || value == '') return '';
  if (value is bool) return value ? 'Yes' : 'No';
  if (spec?.kind == FieldKind.boolean) return value == 1 || value == '1' || value == 'true' ? 'Yes' : 'No';
  if (value is List || value is Map) value = redactInspect(value, secret: isSecretSetting);
  if (value is List) {
    if (value.isEmpty) return '';
    return value.map((v) => v is Map ? _pairs(v) : '$v').join(value.first is Map ? '\n' : ', ');
  }
  if (value is Map) return _pairs(value);
  if (value is num) {
    final k = key.toLowerCase();
    if (_times.contains(k) || (k.endsWith('time') && value > 1000000000)) {
      return value <= 0 ? '' : Fmt.dateTime((value * 1000).toInt());
    }
    if (value > 1024 && _sizes.any((s) => k == s || k.endsWith('-$s') || k.endsWith('_$s'))) return Fmt.bytes(value);
    if (value is double) return value.toStringAsFixed(value.abs() < 10 ? 2 : 1);
  }
  final label = spec?.optionLabels['$value'];
  return label ?? '$value'.trimRight();
}

const _times = {
  'expire', 'starttime', 'endtime', 'ctime', 'next-run', 'last-run-endtime', 'notbefore', 'notafter', 'time', //
  'installtime', 'last-sync', 'last-update', 'locked-until', 'last-backup', 'backup-time', 'nextduedate',
};
const _sizes = {
  'size',
  'bytes',
  'used',
  'total',
  'avail',
  'free',
  'maxmem',
  'maxdisk',
  'mem',
  'memory-bytes',
  'capacity',
};

String _pairs(Map<dynamic, dynamic> v) {
  if (v.values.any((e) => e is Map || e is List)) return const JsonEncoder.withIndent('  ').convert(v);
  return [
    for (final e in v.entries)
      if (e.value != null) '${e.key}=${e.value is bool ? (e.value == true ? 'yes' : 'no') : e.value}',
  ].join(', ');
}
