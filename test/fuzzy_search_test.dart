import 'package:flutter_test/flutter_test.dart';
import 'package:lunar_iptv_player/core/utils/fuzzy_search.dart';

void main() {
  bool m(String q, String name) => FuzzyQuery(q).matches(name);

  test('exact substring still matches and ranks first', () {
    final q = FuzzyQuery('star');
    expect(q.score('Star Bharat HD'), 4);
    expect(q.score('IN: Star Bharat'), 3);
    final r = q.filter(['Zee TV', 'Star Bharat', 'IN: Star Gold'], (s) => s);
    expect(r.first, 'Star Bharat'); // original order kept among exact hits
    expect(r, ['Star Bharat', 'IN: Star Gold']);
  });

  test('typos and missing letters find the title', () {
    expect(m('kabir sing', 'Kabir Singh (2019)'), isTrue);
    expect(m('kbir singh', 'Kabir Singh (2019)'), isTrue);
    expect(m('limitles', 'Limitless (2011)'), isTrue);
    expect(m('ptc punjbi', 'PB | PTC PUNJABI'), isTrue);
    expect(m('incredibels', 'Incredibles 2 (2018)'), isTrue);
    expect(m('mirzapur', 'Mirzapur'), isTrue);
    expect(m('mirzpur', 'Mirzapur'), isTrue);
  });

  test('spacing and punctuation differences', () {
    expect(m('starbharat', 'IN: STAR BHARAT (FHD)'), isTrue);
    expect(m('kgf', 'K.G.F: Chapter 1 (2018)'), isTrue);
  });

  test('unrelated names do not match', () {
    expect(m('kabir', 'Limitless (2011)'), isFalse);
    expect(m('zee', 'Star Gold'), isFalse);
    expect(m('news', 'Sony Sab'), isFalse);
    // Short words must be exact (no fuzzy on 3 letters).
    expect(m('abc', 'ABP News'), isFalse);
  });

  test('close spellings come after exact matches', () {
    final r = FuzzyQuery('singh').filter([
      'Sing Street',
      'Kabir Singh',
      'Singham',
    ], (s) => s);
    expect(r.take(2), ['Kabir Singh', 'Singham']);
  });

  test('fast enough for a big library', () {
    final names = List.generate(60000, (i) => 'Movie title number $i (20${i % 30})');
    final sw = Stopwatch()..start();
    FuzzyQuery('movei titel').filter(names, (s) => s);
    expect(sw.elapsedMilliseconds, lessThan(3000));
  });
}
