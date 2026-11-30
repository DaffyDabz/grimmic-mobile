/// The Kokoro engine's orchestration: phonemise, tokenise, pick the style,
/// synthesise, play, and sweep the highlight. The three native pieces are
/// faked, so this runs anywhere.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/kokoro_tts.dart';
import 'package:grimmic/core/kokoro/tokenizer.dart';
import 'package:grimmic/core/kokoro/voice_bank.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/core/wav.dart';

/// Replays the phonemes the REAL espeak-ng produced for the fixture
/// sentences, so the rest of the chain is exercised with true input.
class FixturePhonemizer implements Phonemizer {
  FixturePhonemizer(this.byText);
  final Map<String, String> byText;
  final asked = <String>[];
  bool loaded = false;
  String? failWith;

  @override
  Future<void> load() async => loaded = true;

  @override
  Future<String> phonemize(String text, {String lang = 'en-gb'}) async {
    asked.add(text);
    if (failWith != null) throw StateError(failWith!);
    return byText[text] ?? 'hɛlˈəʊ';
  }
}

class FakeSession implements KokoroSession {
  FakeSession({this.secondsPerToken = 0.06});
  final double secondsPerToken;
  final calls = <(List<int>, int, double)>[];
  bool loaded = false;
  String? failWith;
  Duration delay = Duration.zero;

  @override
  Future<void> load() async => loaded = true;

  @override
  Future<Float32List> run(
      List<int> tokens, Float32List style, double speed) async {
    calls.add((tokens, style.length, speed));
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (failWith != null) throw StateError(failWith!);
    final n = (tokens.length * secondsPerToken * kokoroSampleRate).round();
    // a quiet ramp, so "is this really audio" checks have something to see
    return Float32List.fromList(
        List.generate(n, (i) => (i % 100) / 200.0 - 0.25));
  }

  @override
  Future<void> close() async {}
}

class FakeSink implements AudioSink {
  final played = <Uint8List>[];
  double volume = 1.0;
  Duration duration = const Duration(milliseconds: 40);
  Completer<void>? _current;

  @override
  Future<void> play(Uint8List wav) async {
    played.add(wav);
    final c = Completer<void>();
    _current = c;
    Timer(duration, () {
      if (!c.isCompleted) c.complete();
    });
    return c.future;
  }

  @override
  Future<void> stop() async {
    final c = _current;
    if (c != null && !c.isCompleted) c.complete();
  }

  @override
  Future<void> setVolume(double v) async => volume = v;

  bool disposed = false;

  bool held = false;

  @override
  Future<bool> hold() async => held = true;

  @override
  Future<bool> resume() async {
    held = false;
    return true;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

late PhonemeVocab vocab;
late VoiceBank voice;
late Map<String, String> phonemesByText;
late List<Map<String, dynamic>> cases;

KokoroTts build({
  FixturePhonemizer? ph,
  FakeSession? sess,
  FakeSink? sink,
  Duration sweep = const Duration(milliseconds: 5),
}) =>
    KokoroTts(
      phonemizer: ph ?? FixturePhonemizer(phonemesByText),
      session: sess ?? FakeSession(),
      vocab: vocab,
      voice: voice,
      sink: sink ?? FakeSink(),
      sweepInterval: sweep,
    );

void main() {
  setUpAll(() {
    vocab = PhonemeVocab.fromJson(
        File('assets/tts/vocab.json').readAsStringSync());
    voice = VoiceBank.fromBytes(
        File('assets/tts/bm_lewis.bin').readAsBytesSync());
    cases = (jsonDecode(File('test/fixtures/tts_fixtures.json')
            .readAsStringSync()) as Map<String, dynamic>)['cases']
        .cast<Map<String, dynamic>>();
    phonemesByText = {
      for (final c in cases) c['text'] as String: c['phonemes'] as String,
    };
  });

  group('the chain', () {
    test('init loads both native pieces before anything is spoken', () async {
      final ph = FixturePhonemizer(phonemesByText);
      final sess = FakeSession();
      final tts = build(ph: ph, sess: sess);
      expect(ph.loaded, isFalse);
      await tts.init();
      expect(ph.loaded, isTrue);
      expect(sess.loaded, isTrue);
    });

    test('a real sentence reaches the model with the desktop\'s own tokens',
        () async {
      final c = cases.first;
      final sess = FakeSession();
      final tts = build(sess: sess);
      await tts.init();
      await tts.speak(c['text'] as String);

      expect(sess.calls, hasLength(1));
      final (tokens, styleLen, speed) = sess.calls.first;
      final want = (c['tokens'] as List).cast<int>();
      expect(tokens, [0, ...want, 0],
          reason: 'the model must get the padded desktop tokens');
      expect(styleLen, styleDim);
      expect(speed, 1.0);
    });

    test('every fixture sentence goes through unchanged', () async {
      for (final c in cases) {
        final sess = FakeSession();
        final tts = build(sess: sess);
        await tts.init();
        await tts.speak(c['text'] as String);
        expect(sess.calls, hasLength(1), reason: '${c['text']}');
        expect(sess.calls.first.$1.length, (c['style_row'] as int) + 2,
            reason: 'wrong token count for ${c['text']}');
      }
    });

    test('what reaches the speaker is a playable 24 kHz wav', () async {
      final sink = FakeSink();
      final tts = build(sink: sink);
      await tts.init();
      await tts.speak(cases.first['text'] as String);

      expect(sink.played, hasLength(1));
      final wav = decodeWav(sink.played.first);
      expect(wav.sampleRate, kokoroSampleRate);
      expect(wav.channels, 1);
      expect(wav.seconds, greaterThan(0.5));
    });

    test('the speed setting is passed to the model, and clamped', () async {
      final sess = FakeSession();
      final tts = build(sess: sess);
      await tts.init();
      await tts.configure(rate: 1.35);
      await tts.speak('Hmm.');
      expect(sess.calls.first.$3, closeTo(1.35, 1e-9));

      await tts.configure(rate: 99);
      await tts.speak('Hmm.');
      expect(sess.calls.last.$3, 2.0, reason: 'an absurd rate must be capped');
    });

    test('volume goes to the sink', () async {
      final sink = FakeSink();
      final tts = build(sink: sink);
      await tts.configure(volume: 0.25);
      expect(sink.volume, 0.25);
    });
  });

  group('finishing and failing', () {
    test('done fires once the audio has played', () async {
      var done = 0;
      final tts = build()..onDone(() => done++);
      await tts.init();
      await tts.speak('Hmm.');
      expect(done, 1);
    });

    test('empty text completes instead of hanging', () async {
      var done = 0;
      final sess = FakeSession();
      final tts = build(sess: sess)..onDone(() => done++);
      await tts.init();
      await tts.speak('   ');
      expect(done, 1);
      expect(sess.calls, isEmpty, reason: 'the model was run on nothing');
    });

    test('text with no sayable characters completes, it does not stall',
        () async {
      var done = 0;
      final sess = FakeSession();
      final ph = FixturePhonemizer({'***': ''});
      final tts = build(ph: ph, sess: sess)..onDone(() => done++);
      await tts.init();
      await tts.speak('***');
      expect(done, 1);
      expect(sess.calls, isEmpty);
    });

    test('a phonemizer failure reports an error and does not fire done',
        () async {
      var done = 0;
      String? err;
      final ph = FixturePhonemizer(phonemesByText)..failWith = 'no espeak';
      final tts = build(ph: ph)
        ..onDone(() => done++)
        ..onError((m) => err = m);
      await tts.init();
      await tts.speak('Hello.');
      expect(err, contains('no espeak'));
      expect(done, 0, reason: 'a failed sentence must not look successful');
      expect(tts.lastError, isNotEmpty);
    });

    test('a model failure is reported the same way', () async {
      String? err;
      final sess = FakeSession()..failWith = 'out of memory';
      final sink = FakeSink();
      final tts = build(sess: sess, sink: sink)..onError((m) => err = m);
      await tts.init();
      await tts.speak('Hello.');
      expect(err, contains('out of memory'));
      expect(sink.played, isEmpty, reason: 'nothing should have been played');
    });
  });

  group('stopping', () {
    test('stop ends playback and suppresses done', () async {
      var done = 0;
      final sink = FakeSink()..duration = const Duration(seconds: 5);
      final tts = build(sink: sink)..onDone(() => done++);
      await tts.init();

      final speaking = tts.speak('A long sentence being read aloud slowly.');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tts.stop();
      await speaking;

      expect(done, 0, reason: 'a stopped sentence must not advance the book');
    });

    test('stopping during synthesis never reaches the speaker', () async {
      final sess = FakeSession()..delay = const Duration(milliseconds: 120);
      final sink = FakeSink();
      final tts = build(sess: sess, sink: sink);
      await tts.init();

      final speaking = tts.speak('Hello there.');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tts.stop();
      await speaking;

      expect(sink.played, isEmpty,
          reason: 'audio synthesised after a stop was played anyway');
    });
  });

  group('the word sweep', () {
    test('words are found, punctuation and all', () {
      expect(wordSpans('Hello there.'), [(0, 5), (6, 12)]);
      expect(wordSpans('  spaced   out  '), [(2, 8), (11, 14)]);
      expect(wordSpans(''), isEmpty);
      expect(wordSpans('   '), isEmpty);
      expect(wordSpans('one\ntwo\tthree'), [(0, 3), (4, 7), (8, 13)]);
    });

    test('the sweep moves forward with the audio and never backwards', () {
      const text = 'The Scarecrow blinked and said nothing at all.';
      final words = wordSpans(text);
      var last = -1;
      for (var f = 0.0; f < 1.0; f += 0.01) {
        final at = wordAtFraction(words, text.length, f);
        expect(at, isNotNull);
        expect(at!.$1, greaterThanOrEqualTo(last),
            reason: 'the highlight jumped back at $f');
        last = at.$1;
      }
    });

    test('it starts on the first word and ends past the last', () {
      const text = 'One two three.';
      final words = wordSpans(text);
      expect(wordAtFraction(words, text.length, 0), words.first);
      expect(wordAtFraction(words, text.length, -1), words.first);
      expect(wordAtFraction(words, text.length, 1.0), isNull);
      expect(wordAtFraction(words, text.length, 2.0), isNull);
    });

    test('a long word holds the highlight longer than a short one', () {
      const text = 'a extraordinarily b';
      final words = wordSpans(text);
      int hits(int index) {
        var n = 0;
        for (var f = 0.0; f < 1.0; f += 0.001) {
          if (wordAtFraction(words, text.length, f) == words[index]) n++;
        }
        return n;
      }

      expect(hits(1), greaterThan(hits(0) * 3),
          reason: 'the sweep should be paced by characters, not by word');
    });

    test('it announces when sound STARTS, not when asked', () async {
      // This engine spends seconds making audio before any is heard. The
      // Narrator sweeps the highlight from the start signal, so a signal
      // sent at the request would send the highlight across a silent
      // sentence — which is exactly what it did on the tablet.
      final order = <String>[];
      final sess = FakeSession()..delay = const Duration(milliseconds: 120);
      final sink = FakeSink()..duration = const Duration(milliseconds: 30);
      final tts = build(sess: sess, sink: sink)
        ..onStarted(() => order.add('started'))
        ..onDone(() => order.add('done'));
      await tts.init();

      final speaking = tts.speak('The Scarecrow blinked.');
      // while it is still synthesising, nothing has started
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(order, isEmpty,
          reason: 'it claimed to be speaking while still synthesising');
      await speaking;
      expect(order, ['started', 'done']);
    });

    test('it reports no word ranges at all, ever', () async {
      // It used to report the whole sentence when it finished, to land the
      // highlight on the end of the line. The narrator reads any range as
      // proof that the engine tracks words and switches its own sweep off
      // for good, so from the second sentence onwards the highlight sat
      // still. This engine has no word timing to give; saying nothing is
      // the honest answer, and the narrator sweeps instead.
      final seen = <(int, int)>[];
      final sink = FakeSink()..duration = const Duration(milliseconds: 30);
      final tts = build(sink: sink)..onRange((s, e) => seen.add((s, e)));
      await tts.init();
      await tts.speak('The Scarecrow blinked, and there was nothing to say.');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(seen, isEmpty);
    });

    test('it still says when the sentence is done', () async {
      var done = 0;
      final sink = FakeSink()..duration = const Duration(milliseconds: 30);
      final tts = build(sink: sink)..onDone(() => done++);
      await tts.init();
      await tts.speak('Something short.');
      expect(done, 1, reason: 'without this the book stops after one line');
    });
  });

  group('driving the reader', () {
    test('the Narrator walks a real document with this engine', () async {
      final doc = parseDocument(
          'Dorothy lived in Kansas. The Scarecrow blinked. Toto barked.');
      final sink = FakeSink()..duration = const Duration(milliseconds: 5);
      final narrator = Narrator(build(sink: sink), pauseScale: 0);
      await narrator.attach(doc);
      await narrator.playFrom(0);

      // let it run through the document
      for (var i = 0; i < 60 && narrator.state == NarratorState.playing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(narrator.state, NarratorState.idle,
          reason: 'narration never reached the end');
      expect(narrator.index, doc.sentences.length - 1);
      expect(sink.played.length, doc.sentences.length,
          reason: 'every sentence should have been spoken once');
    });

    test('pausing mid-book leaves the reader where it stopped', () async {
      final doc = parseDocument(
          'One sentence here. Two sentence here. Three sentence here.');
      final sink = FakeSink()..duration = const Duration(milliseconds: 200);
      final narrator = Narrator(build(sink: sink), pauseScale: 0);
      await narrator.attach(doc);
      // playFrom completes only when the utterance does, so start it and let
      // it run — this is how the UI calls it too
      final playing = narrator.playFrom(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await narrator.pause();
      await playing;

      expect(narrator.state, NarratorState.paused);
      expect(narrator.index, 1, reason: 'pausing moved the reader');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(narrator.index, 1, reason: 'it advanced after being paused');
    });
  });
}
