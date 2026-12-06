/// Search that forgives typos.
///
/// Exact matches (the name contains what was typed) always come first, as
/// before. When a name doesn't contain the query, it can still match if
/// every typed word is close to a word in the name: "kabir sing",
/// "limitles", "ptc punjbi", "starbharat" all find what was meant.
///
/// Pure Dart with no Flutter imports, so it also runs inside isolates.
class FuzzyQuery {
  /// What was typed, lower case and trimmed.
  final String raw;
  final List<String> _words;
  final String _compact;

  FuzzyQuery(String query)
    : raw = query.toLowerCase().trim(),
      _words = _split(query),
      _compact = _squash(query);

  bool get isEmpty => raw.isEmpty;

  /// How well [name] matches, 0 when it doesn't.
  /// 3+ : contains the query (4 when it starts with it); below 3: a close
  /// spelling, higher is closer.
  double score(String name) {
    if (raw.isEmpty) return 0;
    final lower = name.toLowerCase();
    if (lower.contains(raw)) return lower.startsWith(raw) ? 4 : 3;
    if (_words.isEmpty) return 0;

    // Same letters, different spacing or punctuation ("starbharat",
    // "k.g.f" for "KGF").
    final compactName = _squash(name);
    if (_compact.length >= 3 && compactName.contains(_compact)) return 2.5;

    final nameWords = _split(name);
    if (nameWords.isEmpty) return 0;
    var total = 0.0;
    for (final q in _words) {
      var best = -1.0;
      for (final w in nameWords) {
        final s = _wordScore(q, w);
        if (s > best) best = s;
        if (best >= 1) break;
      }
      if (best < 0) return 0; // every typed word must match something
      total += best;
    }
    // 1..2, closer spellings higher.
    return 1 + total / _words.length;
  }

  /// True when [name] matches at all.
  bool matches(String name) => score(name) > 0;

  /// [items] that match, exact matches first in their original order,
  /// then close spellings, best first.
  List<T> filter<T>(Iterable<T> items, String Function(T) nameOf) {
    if (raw.isEmpty) return items.toList();
    final exact = <T>[];
    final close = <(T, double)>[];
    for (final it in items) {
      final s = score(nameOf(it));
      if (s >= 3) {
        exact.add(it);
      } else if (s > 0) {
        close.add((it, s));
      }
    }
    if (close.isEmpty) return exact;
    close.sort((a, b) => b.$2.compareTo(a.$2));
    return [...exact, for (final c in close) c.$1];
  }

  // ── internals ─────────────────────────────────────────────────────────
  static final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static List<String> _split(String s) => s
      .toLowerCase()
      .split(_nonWord)
      .where((w) => w.isNotEmpty)
      .toList(growable: false);

  static String _squash(String s) => s.toLowerCase().replaceAll(_nonWord, '');

  /// 1 = exact or a prefix of the word; 0..1 = typo; -1 = no match.
  static double _wordScore(String q, String w) {
    if (w.startsWith(q)) return 1;
    final allowed = _allowedTypos(q.length);
    if (allowed == 0) return -1;
    // Compare with the whole word and with its start (the user may still
    // be typing): "punjbi" vs "punjabi", "limitles" vs "limitless".
    var d = _distance(q, w, allowed);
    if (w.length > q.length) {
      final prefix = _distance(q, w.substring(0, q.length), allowed);
      if (prefix < d) d = prefix;
      if (w.length > q.length + 1) {
        final longer = _distance(q, w.substring(0, q.length + 1), allowed);
        if (longer < d) d = longer;
      }
    }
    if (d > allowed) return -1;
    return 1 - d / (allowed + 1);
  }

  /// Short words must be spelled right; longer ones may have a typo or two.
  static int _allowedTypos(int len) => len <= 3
      ? 0
      : len <= 6
      ? 1
      : 2;

  /// Edit distance (insert, delete, change, swap neighbours), giving up
  /// early once it exceeds [max].
  static int _distance(String a, String b, int max) {
    if ((a.length - b.length).abs() > max) return max + 1;
    final n = a.length, m = b.length;
    var prev2 = List<int>.filled(m + 1, 0);
    var prev = List<int>.generate(m + 1, (j) => j);
    var cur = List<int>.filled(m + 1, 0);
    for (var i = 1; i <= n; i++) {
      cur[0] = i;
      var rowMin = cur[0];
      for (var j = 1; j <= m; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var v = prev[j] + 1;
        if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
        if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1) &&
            prev2[j - 2] + 1 < v) {
          v = prev2[j - 2] + 1;
        }
        cur[j] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > max) return max + 1;
      final t = prev2;
      prev2 = prev;
      prev = cur;
      cur = t;
    }
    return prev[m];
  }
}
