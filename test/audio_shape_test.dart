/// Shaping model output so the phone reads the way the desktop does.
///
/// Two defects this pins, both found by comparing against the desktop on
/// the project's own fixture sentences: a second of dead air on every
/// sentence, and the end of a long sentence silently missing.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/audio_shape.dart';
import 'package:grimmic/core/kokoro/kokoro_tts.dart';
import 'package:grimmic/core/kokoro/tokenizer.dart';
import 'package:grimmic/core/kokoro/voice_bank.dart';
import 'package:grimmic/core/wav.dart';

const _sr = 24000;

/// Silence, then a tone, then silence — the shape of everything Kokoro makes.
Float32List _padded(
    {required double leadSeconds,
    required double bodySeconds,
    required double tailSeconds}) {
  final lead = (_sr * leadSeconds).round();
  final body = (_sr * bodySeconds).round();
  final tail = (_sr * tailSeconds).round();
  final out = Float32List(lead + body + tail);
  for (var i = 0; i < body; i++) {
    // well above the 0.004 floor, alternating so it is not a DC offset
    out[lead + i] = i.isEven ? 0.5 : -0.5;
  }
  return out;
}

void main() {
  group('trimming the silence', () {
    test('takes off the dead air and keeps a little padding', () {
      final raw = _padded(leadSeconds: 0.43, bodySeconds: 3.3, tailSeconds: 0.57);
      final cut = trimSilence(raw, _sr);

      final seconds = cut.length / _sr;
      // 3.3 s of speech plus 0.06 s of padding at each end
      expect(seconds, closeTo(3.42, 0.02));
      expect(cut.length, lessThan(raw.length));
    });

    test('leaves the speech itself untouched', () {
      final raw = _padded(leadSeconds: 0.4, bodySeconds: 1.0, tailSeconds: 0.4);
      final cut = trimSilence(raw, _sr);

      var loudRaw = 0, loudCut = 0;
      for (final v in raw) {
        if (v.abs() > 0.004) loudRaw++;
      }
      for (final v in cut) {
        if (v.abs() > 0.004) loudCut++;
      }
      expect(loudCut, loudRaw,
          reason: 'trimming must remove silence, never speech');
    });

    test('keeps the padding it promises', () {
      final raw = _padded(leadSeconds: 0.5, bodySeconds: 0.5, tailSeconds: 0.5);
      final cut = trimSilence(raw, _sr, keep: 0.06);
      final pad = (_sr * 0.06).round();
      // the first `pad` samples should still be the quiet run-in
      for (var i = 0; i < pad - 1; i++) {
        expect(cut[i].abs(), lessThanOrEqualTo(0.004));
      }
    });

    test('a sentence that is silent all through is not returned whole', () {
      final quiet = Float32List(_sr * 4); // four seconds of nothing
      final cut = trimSilence(quiet, _sr);
      expect(cut.length, lessThan(quiet.length));
      expect(cut.length, (_sr * 0.06).round());
    });

    test('an empty buffer survives', () {
      expect(trimSilence(Float32List(0), _sr), isEmpty);
    });
  });

  group('splitting a long sentence', () {
    test('a short one is left alone', () {
      expect(splitPhonemes('hɛlˈəʊ wˈɜːld'), ['hɛlˈəʊ wˈɜːld']);
    });

    test('every piece fits what the model can take', () {
      final long = List.filled(60, 'ðɪs ɪz ə klˈɔːz').join(', ');
      final parts = splitPhonemes(long);
      expect(parts.length, greaterThan(1));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(maxPhonemeRun));
      }
    });

    test('nothing is lost, which is the whole point', () {
      final long = List.filled(60, 'ðɪs ɪz ə klˈɔːz').join(', ');
      final parts = splitPhonemes(long);
      // ignoring the whitespace the joins tidy up, every phoneme survives
      final strip = RegExp(r'\s+');
      expect(parts.join().replaceAll(strip, ''),
          long.replaceAll(strip, ''),
          reason: 'the tokenizer used to CLIP at 510, so the end of a long '
              'sentence was simply never spoken');
    });

    test('it breaks at punctuation, not through a word', () {
      final long = List.filled(60, 'ðɪs ɪz ə klˈɔːz').join(', ');
      for (final p in splitPhonemes(long)) {
        expect(p.startsWith('ðɪs'), isTrue,
            reason: 'a piece beginning mid-word would be audible as a cut');
      }
    });

    test('a clause with no punctuation at all still gets cut on a space', () {
      final runOn = List.filled(200, 'wˈɜːd').join(' ');
      final parts = splitPhonemes(runOn);
      expect(parts.length, greaterThan(1));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(maxPhonemeRun));
        expect(p.startsWith('wˈɜːd'), isTrue);
        expect(p.endsWith('wˈɜːd'), isTrue);
      }
    });

    test('an empty string yields nothing', () {
      expect(splitPhonemes('   '), isEmpty);
    });
  });

  group('the engine end to end', () {
    late PhonemeVocab vocab;
    late VoiceBank voice;

    setUpAll(() {
      vocab = PhonemeVocab.fromJson(
          File('assets/tts/vocab.json').readAsStringSync());
      voice = VoiceBank.fromBytes(
          File('assets/tts/bm_lewis.bin').readAsBytesSync());
    });

    test('a long sentence goes through the model in pieces, not clipped',
        () async {
      final phonemes = List.filled(60, 'ðɪs ɪz ə klˈɔːz').join(', ');
      final sess = _RecordingSession();
      final sink = _Sink();
      final tts = KokoroTts(
        phonemizer: _FixedPhonemizer(phonemes),
        session: sess,
        vocab: vocab,
        voice: voice,
        sink: sink,
      );
      await tts.init();
      await tts.speak('a very long sentence');

      expect(sess.runs.length, greaterThan(1),
          reason: 'one run means the tail was clipped and never spoken');
      for (final tokens in sess.runs) {
        // the two pad tokens are added on top of the phoneme run
        expect(tokens.length, lessThanOrEqualTo(maxPhonemeRun + 2));
      }
      expect(sink.played, hasLength(1),
          reason: 'the pieces belong to one sentence and play as one');
    });

    test('what reaches the player has the dead air taken off', () async {
      final sess = _RecordingSession(
          lead: 0.43, body: 2.0, tail: 0.57, rate: _sr);
      final sink = _Sink();
      final tts = KokoroTts(
        phonemizer: _FixedPhonemizer('hɛlˈəʊ'),
        session: sess,
        vocab: vocab,
        voice: voice,
        sink: sink,
      );
      await tts.init();
      await tts.speak('hello');

      // 44-byte header, 16-bit mono
      final samples = (sink.played.single.length - 44) ~/ 2;
      final seconds = samples / _sr;
      expect(seconds, closeTo(2.12, 0.03),
          reason: 'about a second of silence per sentence is what made the '
              'phone sound stilted next to the desktop');
    });
  });
}

class _FixedPhonemizer implements Phonemizer {
  _FixedPhonemizer(this.phonemes);
  final String phonemes;
  @override
  Future<void> load() async {}
  @override
  Future<String> phonemize(String text, {String lang = 'en-gb'}) async =>
      phonemes;
}

class _RecordingSession implements KokoroSession {
  _RecordingSession(
      {this.lead = 0.0, this.body = 0.5, this.tail = 0.0, this.rate = _sr});

  final double lead;
  final double body;
  final double tail;
  final int rate;
  final runs = <List<int>>[];

  @override
  Future<void> load() async {}

  @override
  Future<Float32List> run(
      List<int> tokens, Float32List style, double speed) async {
    runs.add(tokens);
    final l = (rate * lead).round();
    final b = (rate * body).round();
    final t = (rate * tail).round();
    final out = Float32List(l + b + t);
    for (var i = 0; i < b; i++) {
      out[l + i] = i.isEven ? 0.5 : -0.5;
    }
    return out;
  }

  @override
  Future<void> close() async {}
}

class _Sink implements AudioSink {
  final played = <Uint8List>[];
  @override
  Future<void> play(Uint8List wav) async => played.add(wav);
  @override
  Future<void> stop() async {}
  @override
  Future<void> setVolume(double v) async {}
  bool held = false;

  @override
  Future<bool> hold() async => held = true;

  @override
  Future<bool> resume() async {
    held = false;
    return true;
  }

  @override
  Future<void> dispose() async {}
}

/// Silences the unused-import warning for encodeWav, which the engine uses
/// and this file asserts the size of.
// ignore: unused_element
final _keep = encodeWav;
