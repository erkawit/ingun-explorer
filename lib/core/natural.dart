/// Orders "file 2" before "file 10", ignoring case.
int naturalCompare(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  var i = 0, j = 0;
  bool digit(int c) => c >= 48 && c <= 57;
  while (i < x.length && j < y.length) {
    var c = x.codeUnitAt(i), d = y.codeUnitAt(j);
    if (digit(c) && digit(d)) {
      while (i < x.length - 1 && x.codeUnitAt(i) == 48 && digit(x.codeUnitAt(i + 1))) {
        i++;
      }
      while (j < y.length - 1 && y.codeUnitAt(j) == 48 && digit(y.codeUnitAt(j + 1))) {
        j++;
      }
      var i2 = i, j2 = j;
      while (i2 < x.length && digit(x.codeUnitAt(i2))) {
        i2++;
      }
      while (j2 < y.length && digit(y.codeUnitAt(j2))) {
        j2++;
      }
      if (i2 - i != j2 - j) return (i2 - i) - (j2 - j);
      for (; i < i2; i++, j++) {
        final r = x.codeUnitAt(i) - y.codeUnitAt(j);
        if (r != 0) return r;
      }
      continue;
    }
    if (c != d) return c - d;
    i++;
    j++;
  }
  final r = (x.length - i) - (y.length - j);
  return r != 0 ? r : a.compareTo(b);
}

String formatSize(int n) {
  if (n < 1024) return '$n B';
  const u = ['KB', 'MB', 'GB', 'TB', 'PB'];
  var v = n / 1024, i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v >= 100 ? v.round() : v.toStringAsFixed(1)} ${u[i]}';
}

String formatDate(int ms) {
  if (ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String t(int n) => '$n'.padLeft(2, '0');
  return '${d.year}-${t(d.month)}-${t(d.day)} ${t(d.hour)}:${t(d.minute)}';
}
