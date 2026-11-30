/// Which way a comic reads, per book — matching the desktop.
///
/// It used to be one setting for the whole library, which cannot be right
/// for a shelf holding both One Piece and Where's Waldo: whichever way the
/// switch was thrown, half the comics opened on their last page. Turning
/// Waldo the right way round turned every manga the wrong way.
///
/// The spread offset is the same shape of problem one level down. A bound
/// book opens on a single page and only then falls into spreads, so its
/// pairs run (2,3), (4,5) — left page even. Scans differ in how much front
/// matter they include, and pairing one page out puts the left half of one
/// drawing beside the right half of another.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/store.dart';

void main() {
  Book comic(String id, {bool? rtl, int offset = 0}) => Book(
        id: id,
        title: id,
        file: '$id.cbz',
        ext: '.cbz',
        rtl: rtl,
        spreadOffset: offset,
      );

  group('direction belongs to the book', () {
    test('with nothing set, the app default decides', () {
      expect(comic('a').readsRtl(true), isTrue);
      expect(comic('a').readsRtl(false), isFalse);
    });

    test('a book that has been told ignores the default', () {
      expect(comic('waldo', rtl: false).readsRtl(true), isFalse);
      expect(comic('onepiece', rtl: true).readsRtl(false), isTrue);
    });

    test('two books on one shelf can disagree', () {
      final waldo = comic('waldo', rtl: false);
      final op = comic('onepiece', rtl: true);
      expect([waldo.readsRtl(true), op.readsRtl(true)], [false, true],
          reason: 'this is the whole point: setting one must not move the '
              'other');
    });

    test('clearing it goes back to following the default', () {
      final b = comic('b', rtl: false);
      b.rtl = null;
      expect(b.readsRtl(true), isTrue);
    });
  });

  group('it survives being written and read back', () {
    test('round-trips through json', () {
      final b = comic('w', rtl: false, offset: 1);
      final back = Book.fromJson(
          jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>);
      expect(back.rtl, isFalse);
      expect(back.spreadOffset, 1);
    });

    test('a book saved before these existed still loads', () {
      final j = comic('old', rtl: true, offset: 1).toJson()
        ..remove('rtl')
        ..remove('spread_offset');
      final back = Book.fromJson(
          jsonDecode(jsonEncode(j)) as Map<String, dynamic>);
      expect(back.rtl, isNull, reason: 'absent means "follow the default"');
      expect(back.spreadOffset, 0);
      expect(back.readsRtl(true), isTrue);
    });

    test('junk in the field does not take the library down', () {
      final j = comic('x').toJson();
      j['rtl'] = 'yes please';
      j['spread_offset'] = 'two';
      final back = Book.fromJson(
          jsonDecode(jsonEncode(j)) as Map<String, dynamic>);
      expect(back.rtl, isNull);
      expect(back.spreadOffset, 0);
    });
  });

  group('the spread offset', () {
    // the pairing rule the viewer applies
    List<int> pair(int i, int pages, int off) {
      if (i < off) return [i];
      final left = i - ((i - off) % 2);
      return [
        for (final p in [left, left + 1])
          if (p >= 0 && p < pages) p
      ];
    }

    test('offset 0 pairs from the very first page', () {
      expect(pair(0, 11, 0), [0, 1]);
      expect(pair(3, 11, 0), [2, 3]);
    });

    test('offset 1 leaves the cover alone, then pairs as printed', () {
      expect(pair(0, 11, 1), [0]);
      expect(pair(1, 11, 1), [1, 2]);
      expect(pair(2, 11, 1), [1, 2]);
      expect(pair(4, 11, 1), [3, 4]);
    });

    test('either way, every page appears exactly once', () {
      for (final off in [0, 1]) {
        final seen = <int>{};
        for (var i = 0; i < 11; i++) {
          seen.addAll(pair(i, 11, off));
        }
        expect(seen.toList()..sort(), List.generate(11, (i) => i),
            reason: 'offset $off dropped or doubled a page');
      }
    });

    test('a last odd page stands alone rather than pairing with nothing', () {
      expect(pair(10, 11, 0), [10]);
    });

    test('the two offsets genuinely disagree', () {
      expect(pair(2, 11, 0), isNot(pair(2, 11, 1)),
          reason: 'if these matched, the shift control would do nothing');
    });

    test('shifting twice comes back to where it started', () {
      var off = 0;
      off = (off + 1) % 2;
      off = (off + 1) % 2;
      expect(off, 0);
    });
  });
}
