/// The synthesis lead is a CPU budget, and iOS enforces it.
///
/// An app playing audio in the background gets 80% CPU averaged over 60
/// seconds. Kokoro synthesises on the CPU by design, so the only thing
/// keeping Grimmic under that line is the engine reaching the end of its
/// queue and going idle.
///
/// With lookahead at 40 it never did. Measured on the phone, 2026-08-17:
///
///   Event:         cpu usage
///   Action taken:  Process killed
///   CPU:           48 seconds cpu time over 57 seconds (84% cpu average),
///                  exceeding limit of 80% cpu over 60 seconds
///
/// Three kills in half an hour, mid-chapter, nothing thrown — the process
/// was terminated from outside. A short queue makes synthesis demand-paced
/// instead of continuous, which is what puts the average back under the
/// limit.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/narrator.dart';

void main() {
  test('the synthesis lead stays inside the background CPU budget', () {
    expect(Narrator.lookahead, lessThanOrEqualTo(8),
        reason: 'a long lead keeps the engine permanently behind its own '
            'target, so it never idles and iOS kills the app for using more '
            'than 80% CPU over 60s while playing in the background');
  });

  test('...but is still long enough to cover a stutter', () {
    // One sentence of lead is not a buffer, it is a race.
    expect(Narrator.lookahead, greaterThanOrEqualTo(3));
  });
}
