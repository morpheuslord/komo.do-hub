import 'package:intl/intl.dart';

/// Formatting shared by every screen, so figures read the same everywhere.
abstract final class Fmt {
  static final _int = NumberFormat.decimalPattern();

  static String bytes(num? value, {int decimals = 1}) {
    if (value == null) return '–';
    const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
    var v = value.toDouble();
    var i = 0;
    while (v.abs() >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return i == 0 ? '${v.toStringAsFixed(0)} B' : '${v.toStringAsFixed(decimals)} ${units[i]}';
  }

  static String gb(num? value) {
    if (value == null) return '–';
    if (value >= 1024) return '${(value / 1024).toStringAsFixed(1)} TB';
    if (value >= 100) return '${value.toStringAsFixed(0)} GB';
    return '${value.toStringAsFixed(1)} GB';
  }

  static String percent(num? value, {int decimals = 0}) {
    if (value == null || value.isNaN) return '–';
    return '${value.toStringAsFixed(decimals)}%';
  }

  static String count(num value) => _int.format(value);

  /// "12s ago", "4 min ago", "3 h ago", "2 d ago", or a date.
  static String ago(int? unixMs, {DateTime? now}) {
    if (unixMs == null || unixMs <= 0) return 'never';
    final t = DateTime.fromMillisecondsSinceEpoch(unixMs);
    final n = now ?? DateTime.now();
    final d = n.difference(t);
    if (d.isNegative) return in_(unixMs, now: n);
    if (d.inSeconds < 45) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    if (d.inDays < 7) return '${d.inDays} d ago';
    return DateFormat.yMMMd().format(t);
  }

  /// How long ago in whole words, "3 days ago", for something that must not
  /// read as if it were happening now.
  static String agoWords(int unixMs, {DateTime? now}) {
    final d = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(unixMs));
    String of(int n, String one) => '$n $one${n == 1 ? '' : 's'} ago';
    if (d.inSeconds < 45) return 'just now';
    if (d.inMinutes < 1) return of(1, 'minute');
    if (d.inMinutes < 60) return of(d.inMinutes, 'minute');
    if (d.inHours < 24) return of(d.inHours, 'hour');
    if (d.inDays < 14) return of(d.inDays, 'day');
    if (d.inDays < 60) return of(d.inDays ~/ 7, 'week');
    if (d.inDays < 365) return of(d.inDays ~/ 30, 'month');
    return of(d.inDays ~/ 365, 'year');
  }

  /// "in 5 min" for a time in the future.
  static String in_(int? unixMs, {DateTime? now}) {
    if (unixMs == null || unixMs <= 0) return '–';
    final t = DateTime.fromMillisecondsSinceEpoch(unixMs);
    final d = t.difference(now ?? DateTime.now());
    if (d.inMinutes < 1) return 'in under a minute';
    if (d.inMinutes < 60) return 'in ${d.inMinutes} min';
    if (d.inHours < 24) return 'in ${d.inHours} h';
    return 'on ${DateFormat.MMMd().add_Hm().format(t)}';
  }

  static String dateTime(int? unixMs) {
    if (unixMs == null || unixMs <= 0) return '–';
    return DateFormat.yMMMd().add_Hms().format(DateTime.fromMillisecondsSinceEpoch(unixMs));
  }

  static String time(int? unixMs) {
    if (unixMs == null || unixMs <= 0) return '–';
    return DateFormat.Hms().format(DateTime.fromMillisecondsSinceEpoch(unixMs));
  }

  static String duration(Duration d) {
    if (d.inMilliseconds < 1000) return '${d.inMilliseconds} ms';
    if (d.inSeconds < 60) return '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
    if (d.inMinutes < 60) return '${d.inMinutes} min ${d.inSeconds % 60} s';
    if (d.inHours < 48) return '${d.inHours} h ${d.inMinutes % 60} min';
    return '${d.inDays} days${d.inHours % 24 == 0 ? '' : ' ${d.inHours % 24} h'}';
  }

  /// Sentence case for states Komodo sends as `NotOk`, `not_deployed`,
  /// `running`.
  static String state(String raw) {
    if (raw.isEmpty) return 'Unknown';
    final spaced = raw
        .replaceAll('_', ' ')
        .replaceAllMapped(RegExp(r'(?<=[a-z])([A-Z])'), (m) => ' ${m[1]}')
        .toLowerCase()
        .trim();
    if (spaced == 'ok') return 'Healthy';
    if (spaced == 'not ok') return 'Unreachable';
    return spaced[0].toUpperCase() + spaced.substring(1);
  }

  static String shortId(String id) => id.length > 12 ? id.substring(0, 12) : id;
}
