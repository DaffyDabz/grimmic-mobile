/// Rendering a chapter before reading it.
///
/// A voice slower than real time cannot be scheduled into keeping up — the
/// only cure is to do the work first. These tests pin the parts that make
/// that safe: the audio lands on disk, it is reused rather than remade, a
/// half-written file is never mistaken for one, and the reading can start
/// while the rendering is still going.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/kokoro_tts.dart';
import 'package:grimmic/core/kokoro/tokenizer.dart';
import 'package:grimmic/core/kokoro/voice_bank.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/textproc.dart';

class _Phonemizer implements Phonemizer {
  @override
  Future<void> load() async {}
  @override
  Future<String> phonemize(String text, {String lang = 'en-gb'}) async =>
      'hɛlˈəʊ';
}

class _Session implements KokoroSession {
  _Session();

  /// Every sentence handed to the model, in the order it got there.
  final ran = <List<int>>[];

  /// Raised while a run is in flight, so overlap is detectable.
  int inFlight = 0;
  int maxInFlight = 0;
  Duration delay = Duration.zero;

  @override
  Future<void> load() async {}

  @override
  Future<Float32List> run(
      List<int> tokens, Float32List style, double speed) async {
    ran.add(tokens);
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      return Float32List.fromList(List.filled(2400, 0.1));
    } finally {
      inFlight--;
    }
  }

  @override
  Future<void> close() async {}
}

/// Throws the first time and works after that.
class _FailOnceSession implements KokoroSession {
  int calls = 0;

  @override
  Future<void> load() async {}

  @override
  Future<Float32List> run(
      List<int> tokens, Float32List style, double speed) async {
    if (calls++ == 0) throw StateError('the model fell over');
    return Float32List.fromList(List.filled(2400, 0.1));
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

void main() {
  setUpAll(() {
    vocab =
        PhonemeVocab.fromJson(File('assets/tts/vocab.json').readAsStringSync());
    voice =
        VoiceBank.fromBytes(File('assets/tts/bm_lewis.bin').readAsBytesSync());
  });

  late Directory cache;
  setUp(() => cache = Directory.systemTemp.createTempSync('grimmic_render'));
  tearDown(() {
    if (cache.existsSync()) cache.deleteSync(recursive: true);
  });

  KokoroTts build({_Session? sess, _Sink? sink, Directory? dir}) => KokoroTts(
        phonemizer: _Phonemizer(),
        session: sess ?? _Session(),
        vocab: vocab,
        voice: voice,
        sink: sink ?? _Sink(),
        sweepInterval: const Duration(milliseconds: 5),
      )..cacheDir = dir ?? cache;

  group('preparing a chapter', () {
    test('writes one playable file per sentence', () async {
      final tts = build();
      await tts.init();
      await tts.prepare(['One sentence.', 'And another.', 'A third.']);

      final files = cache.listSync().whereType<File>().toList();
      expect(files, hasLength(3));
      for (final f in files) {
        expect(f.path, endsWith('.wav'));
        // a real RIFF header, not a truncated write
        final head = f.readAsBytesSync().sublist(0, 4);
        expect(utf8.decode(head), 'RIFF');
      }
    });

    test('reports progress for every sentence, including empty ones', () async {
      final tts = build();
      await tts.init();
      final seen = <(int, int)>[];
      await tts.prepare(
        ['One.', '   ', 'Two.'],
        onProgress: (done, total) => seen.add((done, total)),
      );
      expect(seen, [(1, 3), (2, 3), (3, 3)]);
    });

    test('does not render a sentence twice', () async {
      final sess = _Session();
      final tts = build(sess: sess);
      await tts.init();

      await tts.prepare(['Once said.', 'Twice said.']);
      expect(sess.ran, hasLength(2));

      // second pass over the same chapter — nothing left to do
      await tts.prepare(['Once said.', 'Twice said.']);
      expect(sess.ran, hasLength(2));
    });

    test('speaking a prepared sentence never touches the model', () async {
      final sess = _Session();
      final sink = _Sink();
      final tts = build(sess: sess, sink: sink);
      await tts.init();

      await tts.prepare(['Ready and waiting.']);
      final rendered = sess.ran.length;

      await tts.speak('Ready and waiting.');
      expect(sess.ran, hasLength(rendered),
          reason: 'it was already on disk; rendering it again is the bug '
              'this whole feature exists to avoid');
      expect(sink.played, hasLength(1));
      expect(sink.played.single, isNotEmpty);
    });

    test('a rendered chapter survives the app closing', () async {
      final first = _Session();
      final tts = build(sess: first);
      await tts.init();
      await tts.prepare(['Kept between sessions.']);

      // a whole new engine over the same directory, as on a fresh launch
      final second = _Session();
      final sink = _Sink();
      final fresh = build(sess: second, sink: sink);
      await fresh.init();
      await fresh.speak('Kept between sessions.');

      expect(second.ran, isEmpty);
      expect(sink.played, hasLength(1));
    });

    test('a change of speed is a different rendering', () async {
      final sess = _Session();
      final tts = build(sess: sess);
      await tts.init();

      await tts.prepare(['Same words.']);
      await tts.configure(rate: 1.4);
      await tts.prepare(['Same words.']);

      expect(sess.ran, hasLength(2),
          reason: 'audio rendered at one speed must not be played back as '
              'though it were another');
    });

    test('a half-written file is not mistaken for finished audio', () async {
      final sess = _Session();
      final sink = _Sink();
      final tts = build(sess: sess, sink: sink);
      await tts.init();

      // what a kill mid-write leaves behind
      File('${cache.path}${Platform.pathSeparator}stray.wav.part')
          .writeAsBytesSync(List.filled(12, 0));

      await tts.speak('Never rendered.');
      expect(sess.ran, hasLength(1));
      expect(sink.played, hasLength(1));
    });

    test('one render at a time, so the two callers do not fight', () async {
      final sess = _Session()..delay = const Duration(milliseconds: 20);
      final tts = build(sess: sess);
      await tts.init();

      final chapter = tts.prepare(['A.', 'B.', 'C.', 'D.']);
      // the reader presses play while the chapter is still rendering
      final reading = tts.speak('Read me now.');
      await Future.wait([chapter, reading]);

      expect(sess.maxInFlight, 1,
          reason: 'there is one native session; two calls into it at once '
              'contend and both finish later');
    });

    test('the reading and the chapter render never make the same audio twice',
        () async {
      final sess = _Session()..delay = const Duration(milliseconds: 40);
      final sink = _Sink();
      final tts = build(sess: sess, sink: sink);
      await tts.init();

      // the chapter render reaches a sentence at the same moment the reader
      // arrives at it - the exact case that doubled the work on the tablet
      final chapter = tts.prepare(['Shared sentence.', 'Then another.']);
      final reading = tts.speak('Shared sentence.');
      await Future.wait([chapter, reading]);

      final shared =
          sess.ran.where((t) => t.isNotEmpty).length;
      expect(shared, 2,
          reason: 'two sentences exist, so exactly two renders should have '
              'happened; a third means the shared one was made twice');
      expect(sink.played, hasLength(1));
    });

    test('a failed render does not poison later attempts at that sentence',
        () async {
      final sess = _FailOnceSession();
      final sink = _Sink();
      final tts = KokoroTts(
        phonemizer: _Phonemizer(),
        session: sess,
        vocab: vocab,
        voice: voice,
        sink: sink,
        sweepInterval: const Duration(milliseconds: 5),
      )..cacheDir = cache;
      await tts.init();

      await tts.prepare(['Awkward one.']);
      expect(cache.listSync().whereType<File>(), isEmpty);

      // asking again must actually try again, not hand back the failure
      await tts.prepare(['Awkward one.']);
      expect(cache.listSync().whereType<File>(), hasLength(1));
    });

    test('reading starts without waiting for the whole chapter', () async {
      final sess = _Session()..delay = const Duration(milliseconds: 30);
      final sink = _Sink();
      final tts = build(sess: sess, sink: sink);
      await tts.init();

      final chapter =
          tts.prepare(List.generate(8, (i) => 'Sentence number $i.'));
      await tts.speak('Wanted right now.');

      expect(sink.played, hasLength(1),
          reason: 'a sentence wanted for playing slots in after at most one '
              'other, rather than behind the entire chapter');
      expect(sess.ran.length, lessThan(8));
      tts.cancelPrepare();
      await chapter;
    });

    test('cancelling stops the rendering and keeps what is done', () async {
      final sess = _Session()..delay = const Duration(milliseconds: 15);
      final tts = build(sess: sess);
      await tts.init();

      final chapter = tts.prepare(List.generate(20, (i) => 'Line $i.'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      tts.cancelPrepare();
      await chapter;

      final made = cache.listSync().whereType<File>().length;
      expect(made, greaterThan(0));
      expect(made, lessThan(20));
    });

    test('stopping playback does not throw away a chapter render', () async {
      final sess = _Session()..delay = const Duration(milliseconds: 10);
      final tts = build(sess: sess);
      await tts.init();

      final chapter = tts.prepare(List.generate(6, (i) => 'Part $i.'));
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await tts.stop();
      await chapter;

      expect(cache.listSync().whereType<File>(), hasLength(6),
          reason: 'pausing the reading is not a reason to bin minutes of '
              'work the reader asked for');
    });

    test('clearing throws the audio away', () async {
      final tts = build();
      await tts.init();
      await tts.prepare(['One.', 'Two.']);
      expect(tts.cachedBytes, greaterThan(0));

      tts.clearCache();
      expect(tts.cachedBytes, 0);
      expect(cache.listSync().whereType<File>(), isEmpty);
    });

    test('with nowhere to keep it, preparing is simply skipped', () async {
      final sess = _Session();
      final tts = build(sess: sess, dir: cache)..cacheDir = null;
      await tts.init();
      await tts.prepare(['Nowhere to put this.']);
      expect(sess.ran, isEmpty);
      expect(tts.cachedBytes, 0);
    });
  });

  group('the reader asking for a chapter', () {
    test('prepares to the end of the chapter and no further', () async {
      final engine = _CountingEngine();
      final n = Narrator(engine, pauseScale: 0);
      await n.attach(_doc([
        ('Chapter One', true),
        ('First line.', false),
        ('Second line.', false),
        ('Chapter Two', true),
        ('Not this one.', false),
      ]));

      await n.prepareChapter();
      expect(engine.prepared, [
        ['Chapter One', 'First line.', 'Second line.']
      ]);
    });

    test('starts from where the reader is, not from the top', () async {
      final engine = _CountingEngine();
      final n = Narrator(engine, pauseScale: 0);
      await n.attach(_doc([
        ('Heading', true),
        ('Already heard.', false),
        ('Still to come.', false),
      ]));
      await n.jumpTo(2);

      await n.prepareChapter();
      expect(engine.prepared, [
        ['Still to come.']
      ]);
    });

    test('passes progress straight through', () async {
      final engine = _CountingEngine();
      final n = Narrator(engine, pauseScale: 0);
      await n.attach(_doc([('A.', false), ('B.', false)]));

      final seen = <(int, int)>[];
      await n.prepareChapter(onProgress: (d, t) => seen.add((d, t)));
      expect(seen, [(1, 2), (2, 2)]);
    });

    test('only a slow voice is offered the choice', () async {
      expect(Narrator(_CountingEngine()).voiceIsSlow, isFalse);
      expect(Narrator(_CountingEngine(slow: true)).voiceIsSlow, isTrue);
    });
  });
}

/// A document of exactly these sentences, with offsets that line up.
Document _doc(List<(String, bool)> lines) {
  final sentences = <Sentence>[];
  final buffer = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    final (text, heading) = lines[i];
    final start = buffer.length;
    buffer.write(text);
    sentences.add(Sentence(
      text: text,
      speak: text,
      start: start,
      end: buffer.length,
      block: i,
      isHeading: heading,
    ));
    buffer.write('\n\n');
  }
  return Document(buffer.toString(), sentences);
}

/// Records what it was asked to prepare, and nothing else.
class _CountingEngine implements TtsEngine {
  _CountingEngine({this.slow = false});

  final bool slow;
  final prepared = <List<String>>[];
  void Function()? _done;
  void Function()? _started;

  @override
  bool get isSlow => slow;

  @override
  void cancelPrepare() {}

  @override
  Duration? get currentDuration => null;

  @override
  Future<bool> holdAudio() async => false;

  @override
  Future<bool> resumeAudio() async => false;

  @override
  Future<void> dispose() async {}

  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {
    prepared.add(upcoming);
    for (var i = 1; i <= upcoming.length; i++) {
      onProgress?.call(i, upcoming.length);
    }
  }

  @override
  Future<void> init() async {}
  @override
  Future<List<String>> voices() async => const [];
  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {}
  @override
  Future<void> speak(String text) async {
    _started?.call();
    _done?.call();
  }

  @override
  Future<void> stop() async {}
  @override
  void onRange(void Function(int start, int end) cb) {}
  @override
  void onStarted(void Function() cb) => _started = cb;
  @override
  void onDone(void Function() cb) => _done = cb;
  @override
  void onError(void Function(String message) cb) {}
}
