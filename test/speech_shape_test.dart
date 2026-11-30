/// Where the highlight is at each moment of a sentence.
///
/// It walked the sentence at a constant characters-a-second, which is true
/// only of a sentence read without rests. Once a real pause sits at every
/// comma, the same sentence takes longer without gaining any characters,
/// and the highlight arrives at the full stop while the voice is still on
/// the last clause.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/speech_shape.dart';

void main() {
  group('a sentence with no marks', () {
    final plain = SpeechShape.of('Mr Bennet made no answer', 20);

    test('is a straight line, as it always was', () {
      expect(plain.charsAt(0), 0);
      expect(plain.charsAt(0.5), closeTo(0.5, 0.01));
      expect(plain.charsAt(1), closeTo(1, 1e-9));
    });

    test('takes as long as its characters', () {
      expect(plain.seconds, closeTo('Mr Bennet made no answer'.length / 20,
          0.01));
    });
  });

  group('a sentence with rests in it', () {
    const line = 'It is a truth universally acknowledged, that a single man '
        'must be in want of a wife.';
    final shape = SpeechShape.of(line, 20);

    test('takes longer than its characters alone would', () {
      expect(shape.seconds, greaterThan(line.length / 20),
          reason: 'the rest is time in which nothing is said');
    });

    test('starts at the beginning and ends at the end', () {
      expect(shape.charsAt(0), 0);
      expect(shape.charsAt(1), closeTo(1, 1e-9));
    });

    test('never goes backwards', () {
      var last = -1.0;
      for (var t = 0.0; t <= 1.0; t += 0.01) {
        final c = shape.charsAt(t);
        expect(c, greaterThanOrEqualTo(last - 1e-9));
        last = c;
      }
    });

    test('WAITS at the comma instead of gliding through it', () {
      // find the flattest stretch: during a rest the characters do not move
      var flattest = 1.0;
      for (var t = 0.0; t < 0.98; t += 0.02) {
        final d = shape.charsAt(t + 0.02) - shape.charsAt(t);
        if (d < flattest) flattest = d;
      }
      expect(flattest, lessThan(0.005),
          reason: 'there is a rest in this sentence and the highlight '
              'should stand still through it');
    });

    test('is behind a straight line at the comma, not ahead of it', () {
      // the comma falls about 40% of the way through the characters; a
      // straight line would already be past it
      final t = 0.5;
      expect(shape.charsAt(t), lessThan(t + 0.02),
          reason: 'running ahead of the voice is the complaint');
    });
  });

  group('the awkward cases', () {
    test('an empty sentence does not divide by nothing', () {
      final s = SpeechShape.of('', 20);
      expect(s.seconds, 0);
      expect(s.charsAt(0.5), isNot(isNaN));
    });

    test('a nonsense rate falls back to a straight line', () {
      final s = SpeechShape.of('one, two', 0);
      expect(s.charsAt(0.5), closeTo(0.5, 0.01));
    });

    test('reading faster shortens the rests too', () {
      const line = 'one, two, three, four';
      final normal = SpeechShape.of(line, 20);
      final quick = SpeechShape.of(line, 20, rate: 2.0);
      expect(quick.seconds, lessThan(normal.seconds),
          reason: 'a rest that stays put while the words speed up becomes '
              'dead air');
    });

    test('time outside the sentence is clamped, not extrapolated', () {
      final s = SpeechShape.of('one, two', 20);
      expect(s.charsAt(-1), 0);
      expect(s.charsAt(9), closeTo(1, 1e-9));
    });
  });
}
