import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/util/diff.dart';

void main() {
  test('a comparison keeps what both have and turns one into the other', () {
    const a = 'one\ntwo\nthree\nfour', b = 'one\nthree\n3b\nfour\nfive';
    final d = diffLines(a, b);
    expect(
      [
        for (final l in d)
          if (l.$1 != DiffKind.into) l.$2,
      ].join('\n'),
      a,
    );
    expect(
      [
        for (final l in d)
          if (l.$1 != DiffKind.out) l.$2,
      ].join('\n'),
      b,
    );
    expect(d.where((l) => l.$1 == DiffKind.out).map((l) => l.$2), ['two']);
    expect(d.where((l) => l.$1 == DiffKind.into).map((l) => l.$2), ['3b', 'five']);
  });

  test('two long texts with nothing in common don’t take forever', () {
    final a = List.generate(5000, (i) => 'a$i').join('\n'), b = List.generate(5000, (i) => 'b$i').join('\n');
    final d = diffLines(a, b);
    expect(d.length, 10000);
  });
}
