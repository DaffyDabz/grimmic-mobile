/// Selecting a run of text, rather than being given a whole sentence.
///
/// Highlight, Note, Copy and Define all acted on the sentence your finger
/// landed in. A quotation is rarely a whole sentence, and there was no way
/// to get a phrase out of a book at all.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/ui/highlight_text.dart';

const _text = 'Dorothy lived in the midst of the great Kansas prairies, '
    'with Uncle Henry, who was a farmer.';

void main() {
  String sel(int a, int b) {
    final (s, e) = snapToWords(_text, a, b);
    return _text.substring(s, e);
  }

  group('snapping a drag to whole words', () {
    test('a range inside two words takes both whole', () {
      // from the middle of "lived" to the middle of "midst"
      final a = _text.indexOf('lived') + 2;
      final b = _text.indexOf('midst') + 2;
      expect(sel(a, b), 'lived in the midst');
    });

    test('a backwards drag is the same selection', () {
      final a = _text.indexOf('lived') + 2;
      final b = _text.indexOf('midst') + 2;
      expect(sel(b, a), sel(a, b));
    });

    test('an exact word is left exactly alone', () {
      final a = _text.indexOf('Kansas');
      expect(sel(a, a + 6), 'Kansas');
    });

    test('it never begins or ends on a blank', () {
      final a = _text.indexOf('the great') - 1; // on the space
      final b = _text.indexOf('Kansas') - 1; // on the space
      final got = sel(a, b);
      expect(got, isNot(startsWith(' ')));
      expect(got, isNot(endsWith(' ')));
      expect(got, 'the great');
    });

    test('punctuation at the end is kept, not swallowed', () {
      final a = _text.indexOf('prairies');
      expect(sel(a, a + 8), 'prairies');
    });

    test('a hyphenated or apostrophed word stays whole', () {
      const s = "the farmer's wife and a well-worn path";
      final (a, b) = snapToWords(s, s.indexOf('farmer') + 3, s.indexOf('wife'));
      expect(s.substring(a, b), "farmer's wife");
      final (c, d) = snapToWords(s, s.indexOf('well') + 2, s.indexOf('worn') + 2);
      expect(s.substring(c, d), 'well-worn');
    });

    test('a drag that never moved snaps to the word under the finger', () {
      // the app does not call this for a zero-width drag, but if it ever
      // does, a whole word is the only sensible answer
      final at = _text.indexOf('lived') + 2;
      final (a, b) = snapToWords(_text, at, at);
      expect(_text.substring(a, b), 'lived');
    });

    test('offsets past the ends are clamped, not thrown', () {
      expect(() => snapToWords(_text, -50, 9999), returnsNormally);
      final (a, b) = snapToWords(_text, -50, 9999);
      expect(a, 0);
      expect(b, _text.length);
    });

    test('an empty document is safe', () {
      expect(snapToWords('', 0, 5), (0, 0));
    });

    test('the whole selection survives a drag across a line of blanks', () {
      const s = 'first line\n\n   second line';
      final (a, b) = snapToWords(s, s.indexOf('line'), s.indexOf('second') + 3);
      expect(s.substring(a, b), 'line\n\n   second');
    });
  });
}
