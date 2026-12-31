/// One line of a comparison: kept, taken out or put in.
enum DiffKind { same, out, into }

/// The lines that turn [before] into [after]. Texts that have too little in
/// common to compare in time come out as wholly replaced in the middle.
List<(DiffKind, String)> diffLines(String before, String after) {
  final a = before.split('\n'), b = after.split('\n');
  var from = 0, endA = a.length, endB = b.length;
  while (from < endA && from < endB && a[from] == b[from]) {
    from++;
  }
  while (endA > from && endB > from && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }
  final n = endA - from, m = endB - from;
  final out = <(DiffKind, String)>[for (var i = 0; i < from; i++) (DiffKind.same, a[i])];
  if (n * m > 4000000) {
    out
      ..addAll([for (var i = from; i < endA; i++) (DiffKind.out, a[i])])
      ..addAll([for (var i = from; i < endB; i++) (DiffKind.into, b[i])]);
  } else {
    // How long the longest common part is from each pair of lines on.
    final long = List.generate(n + 1, (_) => List.filled(m + 1, 0));
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        long[i][j] = a[from + i] == b[from + j]
            ? long[i + 1][j + 1] + 1
            : (long[i + 1][j] >= long[i][j + 1] ? long[i + 1][j] : long[i][j + 1]);
      }
    }
    var i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a[from + i] == b[from + j]) {
        out.add((DiffKind.same, a[from + i]));
        i++;
        j++;
      } else if (j >= m || (i < n && long[i + 1][j] >= long[i][j + 1])) {
        out.add((DiffKind.out, a[from + i++]));
      } else {
        out.add((DiffKind.into, b[from + j++]));
      }
    }
  }
  return out..addAll([for (var i = endA; i < a.length; i++) (DiffKind.same, a[i])]);
}
