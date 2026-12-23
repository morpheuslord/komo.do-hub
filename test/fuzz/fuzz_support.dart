import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Inputs for the fuzz tests: random JSON, random text and mutations of
/// known-good inputs, from one seeded [Random] so a failure can be replayed.
///
/// `FUZZ_SEED` picks the seed (default 1, so `flutter test` is repeatable)
/// and `FUZZ_RUNS` how many inputs each target gets (default 400). The
/// scheduled fuzz workflow runs with a fresh seed and far more inputs.
class Fuzz {
  Fuzz(this.seed) : r = Random(seed);

  factory Fuzz.fromEnvironment() => Fuzz(int.tryParse(Platform.environment['FUZZ_SEED'] ?? '') ?? 1);

  static int get runs => int.tryParse(Platform.environment['FUZZ_RUNS'] ?? '') ?? 400;

  final int seed;
  final Random r;

  /// Field names the app reads, so random maps reach real code paths.
  static const fields = [
    'id',
    '_id',
    r'$oid',
    'name',
    'template',
    'tags',
    'info',
    'state',
    'status',
    'server_id',
    'server_name',
    'swarm_name',
    'repo',
    'branch',
    'last_run_at',
    'next_scheduled_run',
    'cpu_perc',
    'mem_used_gb',
    'mem_total_gb',
    'disk_used_gb',
    'disk_total_gb',
    'disks',
    'used_gb',
    'total_gb',
    'network_ingress_bytes',
    'network_egress_bytes',
    'swap_used_gb',
    'swap_total_gb',
    'load_average',
    'refresh_ts',
    'polling_rate',
    'image',
    'health',
    'compose_project',
    'networks',
    'volumes',
    'labels',
    'created',
    'stats',
    'ports',
    'IP',
    'PrivatePort',
    'PublicPort',
    'Type',
    'service',
    'container',
    'operation',
    'start_ts',
    'end_ts',
    'success',
    'username',
    'operator',
    'target',
    'type',
    'other_data',
    'logs',
    'version',
    'ts',
    'level',
    'resolved',
    'data',
    'command',
    'created_at',
    'stored_size_kb',
    'error',
    'trace',
    'exp',
  ];

  bool chance(double p) => r.nextDouble() < p;
  T pick<T>(List<T> xs) => xs[r.nextInt(xs.length)];

  /// Text with the characters parsers trip on: controls, quotes, separators,
  /// non-Latin script, emoji, lone surrogates and the odd number words.
  String text([int max = 40]) {
    if (chance(0.1)) {
      return pick(['', ' ', 'NaN', 'Infinity', '-Infinity', '1e400', '-0', '9' * 30, 'null', 'true', '\u0000']);
    }
    final n = r.nextInt(max + 1);
    final b = StringBuffer();
    for (var i = 0; i < n; i++) {
      b.writeCharCode(switch (r.nextInt(10)) {
        0 => r.nextInt(0x20),
        1 => pick([0x22, 0x27, 0x5c, 0x3a, 0x3d, 0x2c, 0x0a, 0x0d, 0x09, 0x23, 0x2d, 0x7c, 0x5b, 0x5d]),
        2 => 0x400 + r.nextInt(0x100),
        3 => 0x1F600 + r.nextInt(0x50),
        4 => 0xD800 + r.nextInt(0x800),
        5 => 0x80 + r.nextInt(0x80),
        _ => 0x20 + r.nextInt(0x5f),
      });
    }
    return b.toString();
  }

  num number() => switch (r.nextInt(8)) {
    0 => r.nextInt(1 << 32) - (1 << 31),
    1 => pick([0, -1, 1, 0x7fffffffffffffff, -0x8000000000000000, 100000000000, 8640000000000001]),
    2 => r.nextDouble() * pick([1, 100, 1e9, 1e300]),
    3 => pick([double.infinity, double.negativeInfinity, double.maxFinite, double.minPositive, -0.0]),
    _ => r.nextInt(1000),
  };

  /// A JSON value as `jsonDecode` could give it (plus the infinities that
  /// `1e400` decodes to), nested up to [depth].
  Object? json([int depth = 4]) {
    final k = r.nextInt(depth <= 0 ? 4 : 7);
    return switch (k) {
      0 => null,
      1 => r.nextBool(),
      2 => number(),
      3 => text(),
      4 => [for (var i = r.nextInt(6); i > 0; i--) json(depth - 1)],
      _ => map(depth - 1),
    };
  }

  Map<String, dynamic> map([int depth = 4]) => {
    for (var i = r.nextInt(10); i > 0; i--) (chance(0.8) ? pick(fields) : text(12)): json(depth),
  };

  List<int> bytes([int max = 64]) => [for (var i = r.nextInt(max + 1); i > 0; i--) r.nextInt(256)];

  /// [seed] with a few bytes flipped, dropped, repeated or inserted.
  String mutate(String seed) {
    final units = seed.codeUnits.toList();
    for (var n = 1 + r.nextInt(4); n > 0; n--) {
      if (units.isEmpty || chance(0.2)) {
        units.insertAll(units.isEmpty ? 0 : r.nextInt(units.length), text(6).codeUnits);
        continue;
      }
      final i = r.nextInt(units.length);
      switch (r.nextInt(4)) {
        case 0:
          units[i] ^= 1 << r.nextInt(7);
        case 1:
          units.removeAt(i);
        case 2:
          units.insertAll(i, units.sublist(i, min(units.length, i + 1 + r.nextInt(8))));
        default:
          units.length = i;
      }
    }
    return String.fromCharCodes(units);
  }

  /// [value] as JSON text, sometimes mutated so it is no longer JSON.
  String mutateJson(Object? value) => chance(0.5) ? encode(value) : mutate(encode(value));

  /// Like `jsonEncode`, but writes the infinities as `1e400`, which is how
  /// they arrive over the wire (`jsonEncode` refuses them).
  static String encode(Object? value) => switch (value) {
    final double d when d.isInfinite => d > 0 ? '1e400' : '-1e400',
    final double d when d.isNaN => '0',
    final List<Object?> l => '[${l.map(encode).join(',')}]',
    final Map<String, dynamic> m => '{${m.entries.map((e) => '${jsonEncode(e.key)}:${encode(e.value)}').join(',')}}',
    _ => jsonEncode(value),
  };
}

/// Runs [body] [Fuzz.runs] times, naming the seed and input number of the
/// first failure so it can be replayed with `FUZZ_SEED`.
void fuzzRuns(Fuzz f, void Function(int i) body) {
  for (var i = 0; i < Fuzz.runs; i++) {
    try {
      body(i);
    } catch (e, st) {
      Error.throwWithStackTrace(StateError('Fuzz failure with FUZZ_SEED=${f.seed}, input $i: $e'), st);
    }
  }
}
