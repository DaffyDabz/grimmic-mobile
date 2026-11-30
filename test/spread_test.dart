/// Pairing pages into spreads.
///
/// The thing that must not break: a page index IS the reading position.
/// Turning spreads on, or nudging the offset, may change what a page sits
/// NEXT TO — it must never change which page you are on, or every bookmark
/// and every percentage in the shelf silently means something else.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/spread.dart';

void main() {
  group('pairing', () {
    test('offset 0 pairs from the very first page', () {
      expect(pagesInSpread(0, 0, 10), [0, 1]);
      expect(pagesInSpread(1, 0, 10), [2, 3]);
      expect(pagesInSpread(4, 0, 10), [8, 9]);
    });

    test('offset 1 stands the cover on its own, then pairs', () {
      expect(pagesInSpread(0, 1, 10), [0]);
      expect(pagesInSpread(1, 1, 10), [1, 2]);
      expect(pagesInSpread(2, 1, 10), [3, 4]);
    });

    test('a leftover last page is shown alone rather than dropped', () {
      expect(pagesInSpread(2, 0, 5), [4]); // 0,1 | 2,3 | 4
      expect(pagesInSpread(2, 1, 4), [3]); // 0 | 1,2 | 3
    });

    test('past the end is empty, not an error', () {
      expect(pagesInSpread(9, 0, 4), isEmpty);
      expect(pagesInSpread(-1, 0, 4), isEmpty);
      expect(pagesInSpread(0, 0, 0), isEmpty);
    });

    test('a one-page book is one spread of one page', () {
      expect(spreadCount(1, 0), 1);
      expect(pagesInSpread(0, 0, 1), [0]);
    });
  });

  group('every page is shown exactly once', () {
    // The real guarantee. If a page appears twice the book stutters; if it
    // appears never it is simply gone, which is what a split spread looks
    // like from the reader's side.
    for (final total in [1, 2, 3, 4, 5, 28, 46, 175, 176, 200, 318]) {
      for (final offset in [0, 1]) {
        test('total=$total offset=$offset', () {
          final seen = <int>[];
          for (var s = 0; s < spreadCount(total, offset); s++) {
            seen.addAll(pagesInSpread(s, offset, total));
          }
          expect(seen, List.generate(total, (i) => i),
              reason: 'pages must come out in order, once each');
        });
      }
    }
  });

  group('a page index still means the reading position', () {
    for (final total in [5, 28, 176, 318]) {
      for (final offset in [0, 1]) {
        test('every page maps back to a spread that contains it '
            '(total=$total offset=$offset)', () {
          for (var page = 0; page < total; page++) {
            final s = spreadOf(page, offset, total);
            expect(pagesInSpread(s, offset, total), contains(page),
                reason: 'page $page landed in spread $s, which does not '
                    'hold it — the reader would jump');
          }
        });
      }
    }

    test('the position reported is the earlier page, never the later one', () {
      // Otherwise opening a spread would nudge your bookmark forward a page
      // every time you looked at it.
      expect(firstPageOf(1, 0, 10), 2);
      expect(firstPageOf(1, 1, 10), 1);
      expect(firstPageOf(0, 1, 10), 0);
    });

    test('nudging the offset keeps you on the same page', () {
      const total = 100;
      for (var page = 0; page < total; page++) {
        final a = spreadOf(page, 0, total);
        final b = spreadOf(page, 1, total);
        expect(pagesInSpread(a, 0, total), contains(page));
        expect(pagesInSpread(b, 1, total), contains(page),
            reason: 'changing the offset moved the reader off page $page');
      }
    });
  });

  group('which side each page is on', () {
    test('a comic reads left to right', () {
      expect(laidOut([2, 3], rtl: false), [2, 3]);
    });

    test('manga puts the earlier page on the right', () {
      expect(laidOut([2, 3], rtl: true), [3, 2]);
    });

    test('a lone page is a lone page either way', () {
      expect(laidOut([7], rtl: true), [7]);
      expect(laidOut([7], rtl: false), [7]);
    });
  });

  group('when there is room', () {
    test('a landscape tablet has room', () {
      expect(fitsSpread(1920, 1200), isTrue);
    });

    test('a portrait tablet does not', () {
      expect(fitsSpread(1200, 1920), isFalse);
    });

    test('nor does a phone on its side, where two pages would be stamps', () {
      expect(fitsSpread(850, 400), isFalse);
    });
  });
}
