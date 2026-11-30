/// Resting on the marks.
///
/// The model knows a comma is there but gives it a fraction of a beat, so
/// a long sentence of clauses comes out as one breathless run. A reader
/// hears a comma as a rest.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/voice/piper_tts.dart';

void main() {
  List<String> textOf(String s) =>
      PiperTts.clauses(s).map((c) => c.$1).toList();
  List<double> restOf(String s) =>
      PiperTts.clauses(s).map((c) => c.$2).toList();

  test('a sentence with no marks is left whole', () {
    expect(textOf('Mr Bennet made no answer'), ['Mr Bennet made no answer']);
    expect(restOf('Mr Bennet made no answer'), [0]);
  });

  test('it breaks at commas, keeping the comma with its clause', () {
    expect(
        textOf('It is a truth universally acknowledged, that a single man '
            'must be in want of a wife.'),
        [
          'It is a truth universally acknowledged,',
          'that a single man must be in want of a wife.',
        ]);
  });

  test('the mark decides how long the rest is', () {
    final r = restOf('one, two; three: four');
    expect(r[0], 0.22, reason: 'a comma is a short rest');
    expect(r[1], 0.34, reason: 'a semicolon is a longer one');
    expect(r[2], 0.34);
    expect(r.last, 0, reason: 'nothing rests after the last clause');
  });

  test('every word survives the split', () {
    const line = 'However little known the feelings or views of such a man '
        'may be, this truth is so well fixed in the minds of the '
        'surrounding families, that he is considered as the rightful '
        'property of some one or other of their daughters.';
    final rejoined = textOf(line).join(' ');
    for (final word in line.split(RegExp(r'\s+'))) {
      expect(rejoined, contains(word.replaceAll(RegExp(r'[^A-Za-z]'), '')),
          reason: 'lost "$word"');
    }
  });

  test('a mark stranded on its own is not a clause', () {
    // splitting can leave punctuation with no words in it; running the
    // model on that costs a whole inference and produces nothing
    expect(textOf('Yes, , no'), ['Yes,', 'no']);
    expect(textOf(' , '), isEmpty);
  });

  test('an em dash rests, a hyphenated word barely does', () {
    expect(restOf('here—there')[0], 0.30);
    expect(restOf('well-worn path')[0], 0.12);
  });

  test('empty text yields nothing to say', () {
    expect(PiperTts.clauses(''), isEmpty);
    expect(PiperTts.clauses('   '), isEmpty);
  });
}
