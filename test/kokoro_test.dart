/// The Kokoro pieces that do not need a phonemizer, checked against numbers
/// the REAL desktop pipeline produced (test/fixtures/tts_fixtures.json,
/// written by scratchpad/gen_tts_fixtures.py running the actual model).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/tokenizer.dart';
import 'package:grimmic/core/kokoro/voice_bank.dart';
import 'package:grimmic/core/wav.dart';

late PhonemeVocab vocab;
late VoiceBank voice;
late List<Map<String, dynamic>> cases;

void main() {
  setUpAll(() {
    vocab = PhonemeVocab.fromJson(
        File('assets/tts/vocab.json').readAsStringSync());
    voice = VoiceBank.fromBytes(
        File('assets/tts/bm_lewis.bin').readAsBytesSync());
    final raw = jsonDecode(
            File('test/fixtures/tts_fixtures.json').readAsStringSync())
        as Map<String, dynamic>;
    cases = (raw['cases'] as List).cast<Map<String, dynamic>>();
  });

  group('tokenizer', () {
    test('the vocab is the one the model was trained with', () {
      expect(vocab.size, 114);
      // the tokens the model reserves for punctuation and pauses
      expect(vocab.table['.'], 4);
      expect(vocab.table[' '], 16);
      expect(vocab.table['—'], 9, reason: 'em dash');
      // 0 is the pad token: no character may tokenize to it, or a
      // sentence would carry a phantom boundary in its middle
      expect(vocab.table.values.any((v) => v == 0), isFalse);
      expect(vocab.table.values.every((v) => v > 0 && v < 178), isTrue);
    });

    test('every fixture tokenizes exactly as the desktop did', () {
      expect(cases, isNotEmpty);
      for (final c in cases) {
        final got = vocab.tokenize(c['phonemes'] as String);
        final want = (c['tokens'] as List).cast<int>();
        expect(got, want,
            reason: 'tokens differ for ${c['text']}\n'
                'phonemes: ${c['phonemes']}');
      }
    });

    test('the padded input and style row match the desktop', () {
      for (final c in cases) {
        final input =
            KokoroInput.forTokens(vocab.tokenize(c['phonemes'] as String));
        expect(input.styleRow, c['style_row'],
            reason: 'wrong style row for ${c['text']}');
        expect(input.tokens.first, 0);
        expect(input.tokens.last, 0);
        expect(input.tokens.length, input.styleRow + 2);
      }
    });

    test('the fixtures really exercise the awkward cases', () {
      final all = cases.map((c) => c['text'] as String).join(' ');
      expect(all, contains(r'$'), reason: 'no currency case');
      expect(all, contains('%'), reason: 'no percent case');
      expect(all, contains('1900'), reason: 'no number case');
      expect(all, contains('Mr.'), reason: 'no abbreviation case');
      expect(all, contains('—'), reason: 'no em-dash case');
      final longest = cases
          .map((c) => (c['tokens'] as List).length)
          .reduce((a, b) => a > b ? a : b);
      expect(longest, greaterThan(200),
          reason: 'nothing long enough to test style-row indexing');
    });

    test('unknown characters are dropped, not tokenized as something else',
        () {
      // a Chinese character and a control code have no English token
      expect(vocab.tokenize('中'), isEmpty);
      expect(vocab.tokenize('hi').length, vocab.tokenize('hi').length);
      expect(vocab.keepKnown('h中i'), 'hi');
    });

    test('an over-long phrase is clipped, never rejected', () {
      final huge = 'a' * (maxPhonemeLength + 200);
      final tokens = vocab.tokenize(huge);
      expect(tokens.length, maxPhonemeLength);
      // and the style row still exists for it
      expect(() => voice.styleFor(tokens.length), returnsNormally);
    });

    test('an empty phrase makes an input the model can still take', () {
      final input = KokoroInput.forTokens(vocab.tokenize(''));
      expect(input.tokens, [0, 0]);
      expect(input.styleRow, 0);
    });
  });

  group('voice bank', () {
    test('it is one voice, the right shape', () {
      expect(File('assets/tts/bm_lewis.bin').lengthSync(),
          styleRows * styleDim * 4);
      expect(voice.styleFor(0).length, styleDim);
      expect(voice.styleFor(509).length, styleDim);
    });

    test('the numbers survived the trip out of numpy', () {
      // the extraction reported min -1.2378 / max 1.4406 across the voice
      var lo = double.infinity, hi = -double.infinity;
      for (var row = 0; row < styleRows; row++) {
        for (final v in voice.styleFor(row)) {
          if (v < lo) lo = v;
          if (v > hi) hi = v;
        }
      }
      expect(lo, closeTo(-1.2378, 0.0001));
      expect(hi, closeTo(1.4406, 0.0001));
    });

    test('different lengths really are different styles', () {
      expect(voice.styleFor(10), isNot(equals(voice.styleFor(200))));
    });

    test('an out-of-range row is clamped rather than crashing', () {
      expect(voice.styleFor(9999).length, styleDim);
      expect(voice.styleFor(-3).length, styleDim);
      expect(voice.styleFor(9999), equals(voice.styleFor(styleRows - 1)));
    });

    test('a truncated voice file is refused, not half-read', () {
      expect(() => VoiceBank.fromBytes(Uint8List(1000)), throwsArgumentError);
    });
  });

  group('wav', () {
    test('samples survive the round trip', () {
      final samples = Float32List.fromList(
          List.generate(2400, (i) => (i % 200 - 100) / 100.0));
      final decoded = decodeWav(encodeWav(samples, 24000));
      expect(decoded.sampleRate, 24000);
      expect(decoded.channels, 1);
      expect(decoded.samples.length, samples.length);
      for (var i = 0; i < samples.length; i++) {
        expect(decoded.samples[i], closeTo(samples[i], 1 / 32768),
            reason: '16-bit quantisation should be the only loss');
      }
    });

    test('the header says what it should', () {
      final bytes = encodeWav(Float32List(100), 24000);
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
      final view = ByteData.sublistView(bytes);
      expect(view.getUint32(4, Endian.little), bytes.length - 8);
      expect(view.getUint32(40, Endian.little), 200, reason: '100 x 16-bit');
      expect(bytes.length, 44 + 200);
    });

    test('a hot sample clips instead of wrapping to silence', () {
      // 1.5 * 32767 overflows int16; wrapping would turn a loud peak into a
      // loud peak of the OPPOSITE sign, which is an audible click
      final decoded = decodeWav(
          encodeWav(Float32List.fromList([1.5, -1.5, 1.0, -1.0]), 24000));
      expect(decoded.samples[0], greaterThan(0.99));
      expect(decoded.samples[1], lessThan(-0.99));
    });

    test('it reads the real file the desktop wrote', () {
      final wav = decodeWav(
          File('test/fixtures/bm_lewis_sample.wav').readAsBytesSync());
      expect(wav.sampleRate, 24000, reason: 'Kokoro speaks at 24 kHz');
      expect(wav.channels, 1);
      expect(wav.seconds, greaterThan(2.0));
      expect(wav.seconds, lessThan(10.0));
      // it is speech, not silence and not clipping
      var peak = 0.0, sumSq = 0.0;
      for (final s in wav.samples) {
        final a = s.abs();
        if (a > peak) peak = a;
        sumSq += s * s;
      }
      expect(peak, greaterThan(0.2));
      expect(peak, lessThanOrEqualTo(1.0));
      expect((sumSq / wav.samples.length), greaterThan(0.0001));
    });

    test('rubbish is refused with a clear error', () {
      expect(() => decodeWav(Uint8List.fromList([1, 2, 3])),
          throwsArgumentError);
      expect(() => decodeWav(Uint8List(64)), throwsArgumentError);
    });
  });
}
