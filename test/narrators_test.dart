/// Telling the male narrators from the female ones.
///
/// LibriTTS publishes no speaker metadata anywhere reachable, so all 904
/// voices were measured by pitch. These pin the table that came out of it
/// and the stepping that uses it.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/voice/narrators.dart';

void main() {
  late Narrators real;

  setUpAll(() {
    real = Narrators(
        File('assets/tts/libritts_r-speakers.txt').readAsStringSync());
  });

  group('the measured table', () {
    test('has one label per narrator', () {
      expect(real.count, 904);
    });

    test('says only M, F or unsure', () {
      expect(RegExp(r'^[MF?]+$').hasMatch(real.labels), isTrue);
    });

    test('found a useful number of male voices', () {
      final male = [
        for (var i = 0; i < real.count; i++)
          if (real.of(i) == NarratorKind.male) i
      ];
      expect(male.length, greaterThan(300),
          reason: 'the whole point is not having to hunt for one');
    });

    test('leaves the doubtful ones doubtful rather than guessing', () {
      final unsure = [
        for (var i = 0; i < real.count; i++)
          if (real.of(i) == NarratorKind.unsure) i
      ];
      expect(unsure, isNotEmpty);
      expect(unsure.length, lessThan(real.count ~/ 3),
          reason: 'if most are unsure the measurement told us nothing');
    });
  });

  group('stepping with a filter on', () {
    const t = Narrators('MFM?FM');

    test('forward lands on the next one of that kind', () {
      expect(t.next(0, NarratorKind.male), 2);
      expect(t.next(2, NarratorKind.male), 5);
    });

    test('backward does too', () {
      expect(t.next(5, NarratorKind.male, step: -1), 2);
      expect(t.next(2, NarratorKind.male, step: -1), 0);
    });

    test('it wraps rather than stopping at the end', () {
      expect(t.next(5, NarratorKind.male), 0);
      expect(t.next(1, NarratorKind.female), 4);
    });

    test('no filter just moves by one, and stays in range', () {
      expect(t.next(0, null), 1);
      expect(t.next(0, null, step: -1), 0);
      expect(t.next(5, null), 5);
    });

    test('a kind that does not exist leaves you where you are', () {
      const only = Narrators('MMM');
      expect(only.next(1, NarratorKind.female), 1,
          reason: 'a filter must never strand the reader on a voice they '
              'cannot move off');
    });

    test('an unlabelled voice still steps, one at a time', () {
      // nothing is known about these, so a filter cannot mean anything —
      // moving by one is the only honest behaviour. The picker clamps it
      // to the voice's real range.
      expect(Narrators.none.next(3, NarratorKind.male), 4);
      expect(Narrators.none.next(3, null), 4);
      expect(Narrators.none.next(3, null, step: -1), 2);
      expect(Narrators.none.of(7), NarratorKind.unsure);
    });
  });
}
