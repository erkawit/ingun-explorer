import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'query.dart';

/// Lower case for ASCII bytes; the rest stays.
final Uint8List _low = Uint8List.fromList([for (var i = 0; i < 256; i++) i >= 65 && i <= 90 ? i + 32 : i]);

Uint8List foldBytes(String s) {
  final b = utf8.encode(s), o = Uint8List(b.length);
  for (var i = 0; i < b.length; i++) {
    o[i] = _low[b[i]];
  }
  return o;
}

/// The names of all files in one place (a drive, a server), in flat arrays:
/// about 45 bytes a file. Rows never move, and a folder's row is always lower
/// than the rows of what is in it.
class NameIndex {
  NameIndex([int room = 1 << 12])
      : _heap = Uint8List(room * 24),
        _off = Uint32List(room),
        _len = Uint16List(room),
        _flag = Uint8List(room),
        _parent = Int32List(room),
        _size = Uint32List(room),
        _time = Uint32List(room);

  /// All names one after the other, each followed by a zero.
  Uint8List _heap;
  Uint32List _off;
  Uint16List _len;
  Uint8List _flag;
  Int32List _parent;
  Uint32List _size, _time;
  int _used = 0;

  /// Rows in use, gone ones included.
  int count = 0;
  int gone = 0;
  int get alive => count - gone;

  static const _dir = 1, _gone = 2;

  /// Rows below [_sorted] in the order of their names.
  Uint32List _order = Uint32List(0);
  int _sorted = 0;

  /// While a scan runs: the children of each folder as linked lists.
  Int32List? _first, _next;

  /// Folders were removed, and what was in them has yet to follow.
  bool _orphans = false;

  int add(String name, int parent, bool isDir, {int size = 0, int time = 0}) {
    final b = utf8.encode(name);
    return addBytes(b, 0, b.length, parent, isDir, packSize(size), time);
  }

  int addBytes(Uint8List b, int from, int len, int parent, bool isDir, int size, int time) {
    if (count == _off.length) _grow(count * 2);
    if (_used + len + 1 > _heap.length) _heap = Uint8List(_heap.length * 2 + len)..setRange(0, _used, _heap);
    final i = count++;
    _off[i] = _used;
    _len[i] = len;
    _flag[i] = isDir ? _dir : 0;
    _parent[i] = parent;
    _size[i] = size;
    _time[i] = time;
    _heap.setRange(_used, _used + len, b, from);
    _used += len + 1;
    final first = _first;
    if (first != null) {
      first[i] = -1;
      if (parent >= 0) {
        _next![i] = first[parent];
        first[parent] = i;
      }
    }
    return i;
  }

  void _grow(int n) {
    _off = Uint32List(n)..setRange(0, count, _off);
    _len = Uint16List(n)..setRange(0, count, _len);
    _flag = Uint8List(n)..setRange(0, count, _flag);
    _parent = Int32List(n)..setRange(0, count, _parent);
    _size = Uint32List(n)..setRange(0, count, _size);
    _time = Uint32List(n)..setRange(0, count, _time);
    if (_first != null) {
      _first = Int32List(n)..setRange(0, count, _first!);
      _next = Int32List(n)..setRange(0, count, _next!);
    }
  }

  /// Sizes from 2 GB are kept in kilobytes, so that 32 bits do for all.
  static int packSize(int n) => n < 0x80000000 ? (n < 0 ? 0 : n) : 0x80000000 | (n >> 10).clamp(0, 0x7fffffff);

  int size(int i) => _size[i] < 0x80000000 ? _size[i] : (_size[i] & 0x7fffffff) << 10;

  /// Not the size itself, but it grows with it; for sorting.
  int rawSize(int i) => _size[i];

  /// Seconds since 1970; 0 = unknown.
  int time(int i) => _time[i];
  int parent(int i) => _parent[i];
  bool isDir(int i) => _flag[i] & _dir != 0;
  bool isGone(int i) => _flag[i] & _gone != 0;
  String name(int i) => utf8.decode(Uint8List.sublistView(_heap, _off[i], _off[i] + _len[i]), allowMalformed: true);

  String path(int i, [String? separator]) {
    final sep = separator ?? Platform.pathSeparator;
    final parts = <String>[];
    for (var k = i; k >= 0; k = _parent[k]) {
      parts.add(name(k));
    }
    final b = StringBuffer(parts.last);
    var open = parts.last.endsWith(sep);
    for (var k = parts.length - 2; k >= 0; k--) {
      if (!open) b.write(sep);
      open = false;
      b.write(parts[k]);
    }
    return b.toString();
  }

  // ---- keeping up with the disk

  int _scans = 0;

  /// Prepares for [merge] to be called for many folders.
  void beginScan() {
    if (_scans++ > 0) return;
    final first = Int32List(_off.length)..fillRange(0, _off.length, -1), next = Int32List(_off.length);
    // Backwards, so that each list starts with the lowest row.
    for (var i = count - 1; i > 0; i--) {
      if (_flag[i] & _gone != 0) continue;
      final up = _parent[i];
      next[i] = first[up];
      first[up] = i;
    }
    _first = first;
    _next = next;
  }

  bool get scanning => _first != null;
  void endScan() {
    if (--_scans == 0) _first = _next = null;
  }


  /// What is known to be in each of [dirs], when no scan runs.
  Map<int, List<int>> childrenOf(Iterable<int> dirs) {
    final out = {for (final d in dirs) d: <int>[]};
    if (_first != null) {
      out.forEach((d, l) => _kids(d, l));
      return out;
    }
    final want = Uint8List(count);
    for (final d in out.keys) {
      want[d] = 1;
    }
    for (var i = 1; i < count; i++) {
      if (want[_parent[i]] != 0 && _flag[i] & _gone == 0) out[_parent[i]]!.add(i);
    }
    return out;
  }

  void _kids(int dir, List<int> into) {
    for (var k = _first![dir]; k >= 0; k = _next![k]) {
      if (_flag[k] & _gone == 0) into.add(k);
    }
  }

  bool _same(int row, Uint8List b, int from, int len) {
    if (_len[row] != len) return false;
    final heap = _heap, s = _off[row];
    for (var k = 0; k < len; k++) {
      if (heap[s + k] != b[from + k]) return false;
    }
    return true;
  }

  /// Takes over what a folder holds now, [n] entries of [r]. [onDir] hears of
  /// every folder in it and whether it is new. Returns how many rows came or went.
  int merge(int dir, ListingReader r, int n, void Function(int row, bool isNew) onDir, [List<int>? known]) {
    if (known == null) _kids(dir, known = <int>[]);
    // The listing nearly always comes in the order of last time.
    var at = 0, changed = 0;
    Map<String, int>? by;
    for (var e = 0; e < n; e++) {
      r.next();
      int? row;
      if (by == null) {
        if (at < known.length && _same(known[at], r.bytes, r.name, r.length)) {
          row = known[at++];
        } else if (at < known.length) {
          by = {for (; at < known.length; at++) String.fromCharCodes(_heap, _off[known[at]], _off[known[at]] + _len[known[at]]): known[at]};
        }
      }
      if (by != null && row == null) row = by.remove(String.fromCharCodes(r.bytes, r.name, r.name + r.length));
      if (row != null && isDir(row) != r.isDir) {
        _drop(row);
        changed++;
        row = null;
      }
      final isNew = row == null;
      if (row == null) {
        row = addBytes(r.bytes, r.name, r.length, dir, r.isDir, r.size, r.time);
        changed++;
      } else {
        _size[row] = r.size;
        _time[row] = r.time;
      }
      if (r.isDir && r.open) onDir(row, isNew);
    }
    for (final row in by?.values ?? known.skip(at)) {
      _drop(row);
      changed++;
    }
    return changed;
  }

  void _drop(int row) {
    if (isGone(row)) return;
    _flag[row] |= _gone;
    gone++;
    if (isDir(row)) _orphans = true;
  }

  void _sweep() {
    if (!_orphans) return;
    _orphans = false;
    for (var i = 1; i < count; i++) {
      if (_flag[i] & _gone == 0 && _flag[_parent[i]] & _gone != 0) {
        _flag[i] |= _gone;
        gone++;
      }
    }
  }

  final _rows = <String, int>{};

  /// Row of a folder, or -1 when it is not known. [anyCase] where names that
  /// differ only in case are the same.
  int find(String path, {bool anyCase = false, String? separator}) {
    if (count == 0) return -1;
    final sep = separator ?? Platform.pathSeparator;
    String key(String s) => anyCase ? s.toLowerCase() : s;
    var root = name(0);
    if (key(path) == key(root)) return 0;
    if (!root.endsWith(sep)) root += sep;
    if (!key(path).startsWith(key(root))) return key('$path$sep') == key(root) ? 0 : -1;
    var row = 0, at = root;
    for (final part in path.substring(root.length).split(sep)) {
      if (part.isEmpty) continue;
      at += '$part$sep';
      final known = _rows[key(at)];
      if (known != null && !isGone(known)) {
        row = known;
        continue;
      }
      final want = anyCase ? foldBytes(part) : utf8.encode(part);
      row = _child(row, want, anyCase, part);
      if (row < 0) return -1;
      if (_rows.length > 5000) _rows.clear();
      _rows[key(at)] = row;
    }
    return row;
  }

  int _child(int parent, Uint8List want, bool anyCase, String name) {
    bool fits(int i) {
      if (_flag[i] != _dir) return false;
      if (anyCase) return this.name(i).toLowerCase() == name.toLowerCase();
      return _same(i, want, 0, want.length);
    }

    if (_first != null) {
      for (var k = _first![parent]; k >= 0; k = _next![k]) {
        if (fits(k)) return k;
      }
      return -1;
    }
    for (var i = parent + 1; i < count; i++) {
      if (_parent[i] == parent && fits(i)) return i;
    }
    return -1;
  }

  // ---- order by name

  /// "file 2" before "file 10", ignoring ASCII case.
  static int compare(NameIndex x, int a, NameIndex y, int b) {
    final p = x._heap, q = y._heap, low = _low;
    var i = x._off[a], j = y._off[b];
    final i0 = i, j0 = j;
    // The zero after each name ends the loops.
    while (true) {
      final c = low[p[i]], d = low[q[j]];
      if (c >= 48 && c <= 57 && d >= 48 && d <= 57) {
        while (p[i] == 48 && p[i + 1] >= 48 && p[i + 1] <= 57) {
          i++;
        }
        while (q[j] == 48 && q[j + 1] >= 48 && q[j + 1] <= 57) {
          j++;
        }
        var first = 0;
        while (true) {
          final m = p[i] >= 48 && p[i] <= 57, n = q[j] >= 48 && q[j] <= 57;
          if (!m || !n) {
            if (m != n) return m ? 1 : -1;
            break;
          }
          if (first == 0) first = p[i] - q[j];
          i++;
          j++;
        }
        if (first != 0) return first;
        continue;
      }
      if (c != d) return c - d;
      if (c == 0) break;
      i++;
      j++;
    }
    if (x._len[a] != y._len[b]) return x._len[a] - y._len[b];
    for (var k = 0; k < x._len[a]; k++) {
      final r = p[i0 + k] - q[j0 + k];
      if (r != 0) return r;
    }
    return a - b;
  }

  /// The start of a name as a number that sorts the same way. It ends at the
  /// first digit, since "10" comes after "9".
  int _key(int row) {
    final s = _off[row], n = _len[row];
    var k = 0, i = 0;
    for (; i < 7 && i < n; i++) {
      final c = _low[_heap[s + i]];
      if (c >= 48 && c <= 57) {
        k = k << 8 | 48;
        i++;
        break;
      }
      k = k << 8 | c;
    }
    return k << (8 * (7 - i));
  }

  bool _settling = false;

  /// Puts rows added since the last time in order. [pause] is awaited every
  /// few milliseconds, so that searches get their turn.
  Future<void> settle(Future<void> Function() pause) async {
    final from = _sorted, to = count, n = to - from;
    if (n == 0 || _settling) return;
    _settling = true;
    var rows = Uint32List(n), keys = Int64List(n), rows2 = Uint32List(n), keys2 = Int64List(n);
    final m = _Merger(this);
    for (var at = 0; at < n;) {
      final end = at + 20000 < n ? at + 20000 : n;
      for (; at < end; at++) {
        rows[at] = from + at;
        keys[at] = _key(from + at);
      }
      await pause();
    }
    for (var run = 1; run < n; run *= 2) {
      for (var lo = 0; lo < n; lo += 2 * run) {
        final mid = lo + run < n ? lo + run : n, hi = mid + run < n ? mid + run : n;
        m.start(lo, mid, hi);
        while (!m.go(rows, keys, rows2, keys2)) {
          await pause();
          m.budget = 40000;
        }
      }
      final r = rows, k = keys;
      rows = rows2;
      keys = keys2;
      rows2 = r;
      keys2 = k;
    }
    final old = _order, all = Uint32List(to);
    var i = 0, j = 0, o = 0;
    while (i < old.length || j < n) {
      if (o & 0x3fff == 0) await pause();
      all[o++] = j == n || (i < old.length && compare(this, old[i], this, rows[j]) < 0) ? old[i++] : rows[j++];
    }
    _order = all;
    _sorted = to;
    _settling = false;
  }

  int get unsettled => count - _sorted;

  /// Whether a scan was ever completed.
  bool get settled => _sorted > 0;

  // ---- searching

  /// Rows that fit [q], in the order of their rows.
  Uint32List match(Query q, {int under = -1}) {
    _sweep();
    final out = _Rows();
    if (q.never || q.isEmpty || count == 0) return out.take();
    final inside = under > 0 ? _inside(under) : null;
    final paths = [for (final t in q.paths) (t, _pathDirs(t))];
    final flag = _flag, parent = _parent;
    final plain = !q.filtered && inside == null && paths.isEmpty;

    bool rest(int i, int termsDone) {
      if (flag[i] & _gone != 0 || i == 0) return false;
      if (plain && q.terms.length == termsDone) return true;
      if (inside != null && inside[parent[i]] == 0) return false;
      if (q.kind != null && (flag[i] & _dir != 0) != (q.kind == Kind.folder)) return false;
      if (q.minSize > 0 || q.maxSize >= 0) {
        if (flag[i] & _dir != 0) return false;
        final s = size(i);
        if (s < q.minSize || (q.maxSize >= 0 && s > q.maxSize)) return false;
      }
      if (q.after > 0 && _time[i] < q.after) return false;
      if (q.before > 0 && (_time[i] == 0 || _time[i] >= q.before)) return false;
      if (q.exts != null && (flag[i] & _dir != 0 || !q.exts!.contains(_ext(i)))) return false;
      for (var t = termsDone; t < q.terms.length; t++) {
        if (!_has(i, q.terms[t])) return false;
      }
      for (final t in q.not) {
        if (_has(i, t)) return false;
      }
      for (final (t, dirs) in paths) {
        if (dirs[parent[i]] == 0 && !_pathAt(i, t)) return false;
      }
      return true;
    }

    final lead = q.terms.firstOrNull;
    // A pattern is only looked at where its longest plain part is found.
    final done = lead != null && lead.every((x) => x.glob == null) ? 1 : 0;
    if (lead == null || lead.any((x) => x.bytes.isEmpty)) {
      for (var i = 1; i < count; i++) {
        if (rest(i, 0)) out.add(i);
      }
    } else if (lead.length == 1) {
      _scan(lead.single.bytes, (i) {
        if (rest(i, done)) out.add(i);
      });
    } else {
      final seen = Uint8List(count);
      for (final x in lead) {
        _scan(x.bytes, (i) => seen[i] = 1);
      }
      for (var i = 1; i < count; i++) {
        if (seen[i] != 0 && rest(i, done)) out.add(i);
      }
    }
    return out.take();
  }

  /// Finds [n] in all names at once (Horspool): longer words let it skip most
  /// of the bytes. Calls [hit] once per row, in order.
  void _scan(Uint8List n, void Function(int row) hit) {
    final m = n.length - 1, heap = _heap, end = _used, low = _low, off = _off, count = this.count;
    final skip = Uint8List(256)..fillRange(0, 256, n.length > 255 ? 255 : n.length);
    for (var i = 0; i < m; i++) {
      final s = m - i > 255 ? 255 : m - i;
      skip[n[i]] = s;
      if (n[i] >= 97 && n[i] <= 122) skip[n[i] - 32] = s;
    }
    final last = n[m];
    var at = m, row = 0;
    while (at < end) {
      final c = heap[at];
      if (low[c] == last) {
        var k = m - 1;
        while (k >= 0 && low[heap[at - m + k]] == n[k]) {
          k--;
        }
        if (k < 0) {
          final s = at - m;
          // Jump ahead in growing steps: matches may lie far apart.
          var step = 1;
          while (row + step < count && off[row + step] <= s) {
            row += step;
            step *= 2;
          }
          while (step > 0) {
            if (row + step < count && off[row + step] <= s) row += step;
            step >>= 1;
          }
          hit(row);
          if (++row >= count) return;
          at = off[row] + m;
          continue;
        }
      }
      at += skip[c];
    }
  }

  bool _has(int row, List<Word> any) {
    for (final w in any) {
      if (w.bytes.isNotEmpty && _indexOf(w.bytes, _off[row], _off[row] + _len[row]) < 0) continue;
      if (w.glob == null || w.glob!.hasMatch(name(row))) return true;
    }
    return false;
  }

  int _indexOf(Uint8List n, int s, int e) {
    final heap = _heap, low = _low, first = n[0], last = e - n.length;
    for (var i = s; i <= last; i++) {
      if (low[heap[i]] != first) continue;
      var k = 1;
      while (k < n.length && low[heap[i + k]] == n[k]) {
        k++;
      }
      if (k == n.length) return i;
    }
    return -1;
  }

  int _ext(int row) {
    final s = _off[row], e = s + _len[row];
    var k = 0, shift = 0;
    for (var i = e - 1; i > s && shift < 56; i--) {
      final c = _low[_heap[i]];
      if (c == 46) return k;
      k |= c << shift;
      shift += 8;
    }
    return 0;
  }

  Uint8List _inside(int under) {
    final o = Uint8List(count);
    o[under] = 1;
    for (var i = under + 1; i < count; i++) {
      if (_flag[i] & _dir != 0) o[i] = o[_parent[i]];
    }
    return o;
  }

  /// Folders whose whole contents fit the path [t].
  Uint8List _pathDirs(List<Uint8List> t) {
    final o = Uint8List(count);
    for (var i = 0; i < count; i++) {
      if (_flag[i] & _dir == 0) continue;
      if ((i > 0 && o[_parent[i]] != 0) || _pathAt(i, t)) o[i] = 1;
    }
    return o;
  }

  /// Whether [t], a path cut at its separators, ends in the name of [row]: the
  /// last part begins that name, the ones between are whole names above it, and
  /// the first ends one.
  bool _pathAt(int row, List<Uint8List> t) {
    var i = row;
    for (var k = t.length - 1; k >= 0; k--, i = _parent[i]) {
      if (i < 0) return false;
      final n = t[k], s = _off[i];
      var len = _len[i];
      if (i == 0) {
        // The root's name is a path of its own, such as C:\ or /storage/emulated/0.
        while (len > 0 && (_heap[s + len - 1] == 47 || _heap[s + len - 1] == 92)) {
          len--;
        }
        final all = <int>[];
        for (var x = 0; x <= k; x++) {
          if (x > 0) all.add(47);
          all.addAll(t[x]);
        }
        if (k == t.length - 1 && k > 0) return false;
        if (all.length > len) return false;
        for (var x = 0; x < all.length; x++) {
          final c = _heap[s + len - all.length + x];
          if ((c == 92 ? 47 : _low[c]) != all[x]) return false;
        }
        return true;
      }
      if (n.length > len || (k > 0 && k < t.length - 1 && n.length != len)) return false;
      final at = k == t.length - 1 ? s : s + len - n.length;
      for (var x = 0; x < n.length; x++) {
        if (_low[_heap[at + x]] != n[x]) return false;
      }
    }
    return true;
  }

  /// [rows] from [match] in the order of their names. With [q], names that
  /// begin with one of its words come first; also returns how many do.
  (Uint32List, int) byName(Uint32List rows, [Query? q]) {
    final n = rows.length;
    var all = rows;
    if (n > 1) {
      var tail = n;
      while (tail > 0 && rows[tail - 1] >= _sorted) {
        tail--;
      }
      int cmp(int a, int b) => compare(this, a, this, b);
      // While the very first scan runs there is no order yet. A long list then
      // stays as it was found: what people made themselves lies near the top.
      final late = n - tail > 20000 ? rows.sublist(tail) : (rows.sublist(tail)..sort(cmp));
      final List<int> known;
      if (tail < 300) {
        known = rows.sublist(0, tail)..sort(cmp);
      } else {
        final set = Uint32List((_sorted >> 5) + 1);
        for (var i = 0; i < tail; i++) {
          set[rows[i] >> 5] |= 1 << (rows[i] & 31);
        }
        final o = known = Uint32List(tail);
        var k = 0;
        for (final r in _order) {
          if (set[r >> 5] >> (r & 31) & 1 != 0) o[k++] = r;
        }
      }
      if (late.isEmpty || tail == 0) {
        all = tail == 0 ? late : known as Uint32List;
      } else {
        all = Uint32List(n);
        var i = 0, j = 0, o = 0;
        final sorted = late.length <= 20000;
        while (i < tail || j < late.length) {
          if (j == late.length || (i < tail && (!sorted || cmp(known[i], late[j]) < 0))) {
            all[o++] = known[i++];
          } else {
            all[o++] = late[j++];
          }
        }
      }
    }
    if (q == null || q.leads.isEmpty) return (all, 0);
    final out = Uint32List(n), rest = Uint32List(n);
    var a = 0, b = 0;
    for (final r in all) {
      if (_begins(r, q.leads)) {
        out[a++] = r;
      } else {
        rest[b++] = r;
      }
    }
    out.setRange(a, n, rest);
    return (out, a);
  }

  bool _begins(int row, List<Uint8List> any) {
    final s = _off[row];
    for (final n in any) {
      if (n.length > _len[row]) continue;
      var k = 0;
      while (k < n.length && _low[_heap[s + k]] == n[k]) {
        k++;
      }
      if (k == n.length) return true;
    }
    return false;
  }

  /// [rows] with the largest [value] first: a 32-bit one, such as [rawSize].
  static Uint32List byValue(Uint32List rows, int Function(int row) value) {
    // Sorted by 11 bits at a time, lowest first, each time keeping the order.
    final n = rows.length;
    var from = Uint32List.fromList(rows), to = Uint32List(n), keys = Uint32List(n), keys2 = Uint32List(n);
    for (var i = 0; i < n; i++) {
      keys[i] = 0xffffffff - value(rows[i]);
    }
    for (var shift = 0; shift < 32; shift += 11) {
      final start = Uint32List(2049);
      for (var i = 0; i < n; i++) {
        start[(keys[i] >> shift & 2047) + 1]++;
      }
      for (var i = 1; i < 2049; i++) {
        start[i] += start[i - 1];
      }
      for (var i = 0; i < n; i++) {
        final at = start[keys[i] >> shift & 2047]++;
        to[at] = from[i];
        keys2[at] = keys[i];
      }
      (from, to) = (to, from);
      (keys, keys2) = (keys2, keys);
    }
    return from;
  }

  // ---- on disk

  static const _magic = 0x49475832;

  /// The same without the rows that are gone.
  NameIndex compact() {
    _sweep();
    final x = NameIndex(alive + 1024);
    final now = Int32List(count)..fillRange(0, count, -1);
    for (var i = 0; i < count; i++) {
      if (_flag[i] & _gone != 0) continue;
      now[i] = x.addBytes(_heap, _off[i], _len[i], i == 0 ? -1 : now[_parent[i]], isDir(i), _size[i], _time[i]);
    }
    final o = Uint32List(_order.length);
    var n = 0;
    for (final r in _order) {
      if (now[r] >= 0) o[n++] = now[r];
    }
    x._order = o.sublist(0, n);
    x._sorted = n;
    return x;
  }

  void save(String file) {
    _sweep();
    final f = File('$file.tmp').openSync(mode: FileMode.write);
    try {
      f.writeFromSync(Uint32List.fromList([_magic, count, _used, gone, _sorted, _order.length]).buffer.asUint8List());
      void put(TypedData d, int bytes) => f.writeFromSync(Uint8List.view(d.buffer, d.offsetInBytes, bytes));
      put(_off, count * 4);
      put(_parent, count * 4);
      put(_size, count * 4);
      put(_time, count * 4);
      put(_order, _order.length * 4);
      put(_len, count * 2);
      put(_flag, count);
      put(_heap, _used);
    } finally {
      f.closeSync();
    }
    File('$file.tmp').renameSync(file);
  }

  static NameIndex? load(String file) {
    try {
      final b = File(file).readAsBytesSync();
      final h = Uint32List.fromList(Uint32List.sublistView(b, 0, 24));
      if (h[0] != _magic) return null;
      final n = h[1], used = h[2], order = h[5];
      if (b.length != 24 + n * 19 + order * 4 + used || order > n || h[4] > n) return null;
      final x = NameIndex(n + 1024)..count = n;
      if (x._heap.length < used + 65536) x._heap = Uint8List(used + 65536);
      x._used = used;
      x.gone = h[3];
      x._order = Uint32List(order);
      x._sorted = h[4];
      var at = 24;
      void take(TypedData d, int bytes) {
        Uint8List.view(d.buffer).setRange(0, bytes, b, at);
        at += bytes;
      }

      take(x._off, n * 4);
      take(x._parent, n * 4);
      take(x._size, n * 4);
      take(x._time, n * 4);
      take(x._order, order * 4);
      take(x._len, n * 2);
      take(x._flag, n);
      take(x._heap, used);
      return x._sound() ? x : null;
    } catch (_) {
      return null;
    }
  }

  /// A damaged file must not lead outside of the arrays later.
  bool _sound() {
    for (var i = 0; i < count; i++) {
      if (_off[i] + _len[i] >= _used || (i == 0 ? _parent[i] != -1 : _parent[i] < 0 || _parent[i] >= i)) return false;
      if (_heap[_off[i] + _len[i]] != 0 || (i > 0 && _off[i] != _off[i - 1] + _len[i - 1] + 1)) return false;
    }
    return _order.every((r) => r < count);
  }
}

/// A list of rows that grows without boxing them.
class _Rows {
  Uint32List _l = Uint32List(1024);
  int _n = 0;
  void add(int v) {
    if (_n == _l.length) _l = Uint32List(_n * 2)..setRange(0, _n, _l);
    _l[_n++] = v;
  }

  Uint32List take() => Uint32List.sublistView(_l, 0, _n);
}

/// Merges two sorted runs, a part at a time.
class _Merger {
  _Merger(this.ix);
  final NameIndex ix;
  int _i = 0, _j = 0, _mid = 0, _hi = 0, _o = 0;
  int budget = 40000;

  void start(int lo, int mid, int hi) {
    _i = _o = lo;
    _j = _mid = mid;
    _hi = hi;
  }

  /// False when [budget] ran out before the end.
  bool go(Uint32List rows, Int64List keys, Uint32List rows2, Int64List keys2) {
    var i = _i, j = _j, o = _o;
    final mid = _mid, hi = _hi, stop = o + budget < hi ? o + budget : hi, first = o;
    while (o < stop) {
      final bool left;
      if (i == mid) {
        left = false;
      } else if (j == hi) {
        left = true;
      } else {
        final a = keys[i], b = keys[j];
        left = a != b ? a < b : NameIndex.compare(ix, rows[i], ix, rows[j]) < 0;
      }
      final from = left ? i++ : j++;
      rows2[o] = rows[from];
      keys2[o++] = keys[from];
    }
    _i = i;
    _j = j;
    _o = o;
    budget -= o - first;
    return o == hi;
  }
}

/// Entries of folders as they come from the disk, packed for the way between
/// isolates.
class ListingWriter {
  Uint8List _b = Uint8List(1 << 16);
  int _n = 0;
  late ByteData _d = ByteData.sublistView(_b);
  int _countAt = 0;

  void _room(int n) {
    if (_n + n <= _b.length) return;
    _b = Uint8List((_b.length + n) * 2)..setRange(0, _n, _b);
    _d = ByteData.sublistView(_b);
  }

  void folder(int row) {
    _room(8);
    _d.setUint32(_n, row, Endian.little);
    _countAt = _n + 4;
    _d.setInt32(_countAt, 0, Endian.little);
    _n += 8;
  }

  /// The folder could not be read. [gone] = it is not there any more.
  void failed({required bool gone}) {
    _n = _countAt + 4;
    _d.setInt32(_countAt, gone ? -2 : -1, Endian.little);
  }

  void _head(bool isDir, bool open, int size, int time, int len) {
    _d.setInt32(_countAt, _d.getInt32(_countAt, Endian.little) + 1, Endian.little);
    _b[_n] = (isDir ? 1 : 0) | (open ? 2 : 0);
    _d.setUint16(_n + 1, len, Endian.little);
    _d.setUint32(_n + 3, NameIndex.packSize(size), Endian.little);
    _d.setUint32(_n + 7, time < 0 ? 0 : (time > 0xffffffff ? 0xffffffff : time), Endian.little);
    _n += 11;
  }

  /// [open]: a folder to look into, unlike a link to one.
  void entry(String name, bool isDir, {required bool open, int size = 0, int time = 0}) {
    final b = utf8.encode(name);
    if (b.isEmpty || b.length > 0xffff) return;
    _room(11 + b.length);
    _head(isDir, open, size, time, b.length);
    _b.setRange(_n, _n + b.length, b);
    _n += b.length;
  }

  /// The same with a name in UTF-16, [units] of [w] from [at].
  void entry16(Uint16List w, int at, int units, bool isDir, {required bool open, int size = 0, int time = 0}) {
    _room(11 + units * 3);
    final head = _n, b = _b;
    var o = _n + 11;
    for (var i = at; i < at + units; i++) {
      var c = w[i];
      if (c < 0x80) {
        b[o++] = c;
      } else if (c < 0x800) {
        b[o++] = 0xc0 | c >> 6;
        b[o++] = 0x80 | c & 63;
      } else {
        if (c & 0xfc00 == 0xd800 && i + 1 < at + units && w[i + 1] & 0xfc00 == 0xdc00) {
          c = 0x10000 + ((c & 0x3ff) << 10) + (w[++i] & 0x3ff);
          b[o++] = 0xf0 | c >> 18;
          b[o++] = 0x80 | c >> 12 & 63;
        } else {
          b[o++] = 0xe0 | c >> 12;
        }
        b[o++] = 0x80 | c >> 6 & 63;
        b[o++] = 0x80 | c & 63;
      }
    }
    _head(isDir, open, size, time, o - head - 11);
    _n = o;
  }

  Uint8List take() => Uint8List.sublistView(_b, 0, _n);
}

class ListingReader {
  ListingReader(this.bytes) : _d = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData _d;
  int _at = 0;

  bool get more => _at < bytes.length;

  /// Row of the next folder and how many entries follow, or below zero as in
  /// [ListingWriter.failed].
  (int, int) folder() {
    _at += 8;
    return (_d.getUint32(_at - 8, Endian.little), _d.getInt32(_at - 4, Endian.little));
  }

  int name = 0, length = 0, size = 0, time = 0;
  bool isDir = false, open = false;

  void next() {
    final f = bytes[_at];
    isDir = f & 1 != 0;
    open = f & 2 != 0;
    length = _d.getUint16(_at + 1, Endian.little);
    size = _d.getUint32(_at + 3, Endian.little);
    time = _d.getUint32(_at + 7, Endian.little);
    name = _at + 11;
    _at = name + length;
  }
}
