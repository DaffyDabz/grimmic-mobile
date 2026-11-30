/// Splitting text at punctuation and putting it back.
///
/// espeak drops punctuation; Kokoro was trained on phonemes that keep it.
/// Splitting is not cosmetic — phonemizing "p.m." whole gives a different
/// answer from phonemizing "p" and "m" and rejoining with the stops, and
/// the model expects the latter. The chunk phonemizer is faked here, so
/// this runs on the host with no native library.
library;

import 'package:espeak_ffi/punctuation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for espeak: uppercases, so it is obvious which parts went
/// through it and which are punctuation carried across untouched.
String fake(String chunk) => chunk.toUpperCase();

String run(String text) => phonemizePreservingPunctuation(text, fake);

void main() {
  test('a full stop survives', () {
    expect(run('hello there.'), 'HELLO THERE.');
  });

  test('a comma keeps the space that followed it', () {
    expect(run('blinked, and there'), 'BLINKED, AND THERE');
  });

  test('two marks in a row both survive', () {
    expect(run('Well, well! Who?'), 'WELL, WELL! WHO?');
  });

  test('a mark with no space around it joins tightly', () {
    // "3:30" must not become "3 : 30"
    expect(run('3:30'), '3:30');
  });

  test('an abbreviation is split at its stops', () {
    // this is the case that proves the split matters: each piece is
    // phonemized on its own, then rejoined
    expect(run('p.m.'), 'P.M.');
  });

  test('quotes and dashes are kept', () {
    expect(run('She said, "Come here" — and paused…'),
        'SHE SAID, "COME HERE" — AND PAUSED…');
  });

  test('the chunks handed over never contain a mark', () {
    final seen = <String>[];
    phonemizePreservingPunctuation(
        'It was 1900, and Mr. Baum was 44 years old — really.', (c) {
      seen.add(c);
      return c;
    });
    expect(seen, isNotEmpty);
    for (final chunk in seen) {
      for (final mark in defaultMarks.split('')) {
        expect(chunk.contains(mark), isFalse,
            reason: 'chunk "$chunk" still has "$mark" in it');
      }
    }
  });

  test('nothing is lost or invented', () {
    const text = 'One, two. Three! Four? Five…';
    final out = run(text);
    // every mark in, every mark out, in the same order
    String marksOf(String s) =>
        s.split('').where((c) => defaultMarks.contains(c)).join();
    expect(marksOf(out), marksOf(text));
  });

  test('empty and blank text give nothing', () {
    expect(run(''), '');
    expect(run('   '), '');
    expect(run('\n\n'), '');
  });

  test('punctuation alone comes back as itself', () {
    expect(run('...'), '...');
    expect(run('—'), '—');
  });

  test('a leading mark is kept in place', () {
    expect(run('"Come here"'), '"COME HERE"');
    expect(run('…and then'), '…AND THEN');
  });

  test('a long sentence keeps its shape', () {
    const text = 'However little known the feelings or views of such a man '
        'may be, this truth is so well fixed in the minds of the '
        'surrounding families, that he is considered as the rightful '
        'property of some one or other of their daughters.';
    final out = run(text);
    expect(out, endsWith('.'));
    expect(',', isIn(out));
    expect(out.split(',').length, text.split(',').length);
  });
}
