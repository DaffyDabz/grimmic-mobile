/// Mimic mode without a phone: a fake voice that reports word ranges, so the
/// walking, skipping and highlighting logic can be checked on its own.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/reader_screen.dart';

/// Says nothing, but behaves like a voice: reports a couple of word ranges
/// then finishes, unless it is stopped first.
class FakeTts implements TtsEngine {
  final List<String> spoken = [];
  void Function(int, int)? _range;
  void Function()? _done;
  void Function(String)? _error;
  Timer? _timer;
  String? voice;
  double? rate;
  bool stopped = false;

  /// Most Android voices report nothing at all.
  bool reportRanges = true;

  @override
  Future<void> init() async {}

  @override
  Future<List<String>> voices() async => ['Fake Voice'];

  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {
    this.voice = voice;
    this.rate = rate;
  }

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    stopped = false;
    started?.call();
    // one range about a third in, then completion
    _timer = Timer(const Duration(milliseconds: 10), () {
      if (stopped) return;
      if (reportRanges) _range?.call(0, (text.length / 3).round());
      // a voice with no ranges still finishes, just much later than the
      // sweep needs to have started
      _timer = Timer(
          Duration(milliseconds: reportRanges ? 10 : 3000), () {
        if (stopped) return;
        _done?.call();
      });
    });
  }

  @override
  Future<void> stop() async {
    stopped = true;
    _timer?.cancel();
  }

  @override
  void onRange(void Function(int start, int end) cb) => _range = cb;
  @override
  void onDone(void Function() cb) => _done = cb;

  void Function()? started;
  @override
  void onStarted(void Function() cb) => started = cb;
  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {}

  @override
  bool get isSlow => false;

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
  void onError(void Function(String message) cb) => _error = cb;

  /// Let a test make the voice fail, the way a missing voice would.
  void fail(String message) => _error?.call(message);
}

const _body = '''
Chapter One

The first sentence is here. The second sentence follows it. A third one ends
the paragraph.

Another paragraph begins. And it ends.
''';

void main() {
  // A widget test drives a fake clock and can never see a real
  // isolate finish, so parse on this one.
  setUpAll(() {
    bookLoader = parseBookInline;
    // measure the book in one go: slicing it schedules a frame per slice,
    // and pumpAndSettle would never settle
    sliceMeasuring = false;
  });

  setUp(() {
    // one test's book must not be measured for another
    forgetMeasuredPages();
  });

  late Document doc;
  late FakeTts fake;
  late Narrator narrator;

  setUp(() async {
    doc = parseDocument(_body);
    fake = FakeTts();
    // no between-sentence pauses: these tests run on real timers, and a
    // real second after every heading would make them crawl
    narrator = Narrator(fake, pauseScale: 0);
    await narrator.attach(doc);
  });

  test('the pause between sentences is honoured', () async {
    final paced = Narrator(FakeTts());
    await paced.attach(doc);
    // sentence 0 is a heading, and a heading gets the longest beat
    expect(doc.sentences[0].isHeading, isTrue);
    expect(doc.sentences[0].pauseAfter, greaterThan(0.5));

    await paced.playFrom(0);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(paced.index, 0,
        reason: 'it ran straight into the next line with no beat');
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(paced.index, greaterThan(0), reason: 'the beat never ended');
    await paced.stop();
  });

  test('the document parsed into several sentences', () {
    expect(doc.sentences.length, greaterThan(4));
  });

  test('playing speaks the SPEAK text, not the display text', () async {
    await narrator.playFrom(1);
    expect(fake.spoken.single, doc.sentences[1].speak);
    expect(narrator.state, NarratorState.playing);
  });

  test('it walks to the next sentence on its own', () async {
    await narrator.playFrom(0);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(narrator.index, greaterThan(0), reason: 'never advanced');
    expect(fake.spoken.length, greaterThan(1));
  });

  test('word ranges land inside the sentence being read', () async {
    await narrator.playFrom(2);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    final s = doc.sentences[2];
    expect(narrator.wordStart, greaterThanOrEqualTo(s.start));
    expect(narrator.wordEnd, lessThanOrEqualTo(s.end));
    expect(narrator.wordEnd, greaterThanOrEqualTo(narrator.wordStart));
  });

  test('pause stops the voice and stays put', () async {
    await narrator.playFrom(1);
    await narrator.pause();
    final at = narrator.index;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(narrator.state, NarratorState.paused);
    expect(narrator.index, at, reason: 'kept reading after pause');
  });

  test('skip moves a sentence at a time and clamps at the ends', () async {
    await narrator.jumpTo(2);
    await narrator.skip(1);
    expect(narrator.index, 3);
    await narrator.skip(-2);
    expect(narrator.index, 1);
    await narrator.skip(-99);
    expect(narrator.index, 0, reason: 'ran off the start');
    await narrator.skip(9999);
    expect(narrator.index, doc.sentences.length - 1,
        reason: 'ran off the end');
  });

  test('a failed sentence is reported and skipped, not fatal', () async {
    await narrator.playFrom(0);
    fake.fail('voice unavailable');
    expect(narrator.error, contains('voice unavailable'),
        reason: 'the failure was swallowed');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    // one bad sentence must not end an hour of listening
    expect(narrator.state, NarratorState.playing);
    expect(narrator.index, greaterThan(0), reason: 'it did not move on');
  });

  test('a book that fails over and over gives up', () async {
    await narrator.playFrom(0);
    for (var i = 0; i < 12; i++) {
      fake.fail('voice unavailable');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(narrator.state, NarratorState.idle,
        reason: 'it raced through the whole book failing');
  });

  test('a failure while paused does not restart playback', () async {
    await narrator.playFrom(0);
    await narrator.pause();
    final at = narrator.index;
    fake.fail('voice unavailable');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(narrator.index, at);
    expect(narrator.state, isNot(NarratorState.playing));
  });

  group('the fallback word sweep', () {
    /// A voice that never reports word ranges — which is most of them on
    /// Android. Without a fallback the follow-the-words highlight never
    /// moves and the setting looks broken.
    Narrator silentRanges() {
      final mute = FakeTts()..reportRanges = false;
      return Narrator(mute, pauseScale: 0);
    }

    test('the highlight moves even with no ranges from the engine',
        () async {
      final n = silentRanges();
      await n.attach(doc);
      await n.playFrom(1);
      final s = doc.sentences[1];
      expect(n.wordEnd, s.start, reason: 'it should start at the beginning');

      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(n.wordEnd, greaterThan(s.start),
          reason: 'the sweep never ran');
      expect(n.wordEnd, lessThanOrEqualTo(s.end),
          reason: 'the sweep ran past the end of the sentence');
      await n.stop();
    });

    test('it never runs backwards', () async {
      final n = silentRanges();
      await n.attach(doc);
      await n.playFrom(2);
      var last = -1;
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(n.wordEnd, greaterThanOrEqualTo(last));
        last = n.wordEnd;
      }
      await n.stop();
    });

    test('stopping ends the sweep', () async {
      final n = silentRanges();
      await n.attach(doc);
      await n.playFrom(1);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await n.stop();
      final at = n.wordEnd;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(n.wordEnd, at, reason: 'the sweep kept going after a stop');
    });

    test('an engine that DOES report ranges is left alone', () async {
      // the real range should win, and the estimate must not fight it
      await narrator.playFrom(1);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      // this voice finishes in 20 ms, so by now the narrator has moved on —
      // check against wherever it actually is
      final s = narrator.current!;
      expect(narrator.wordEnd, greaterThanOrEqualTo(s.start));
      expect(narrator.wordEnd, lessThanOrEqualTo(s.end),
          reason: 'the highlight ran past the sentence being read');
      await narrator.stop();
    });
  });

  test('it stops at the end of the book instead of looping', () async {
    await narrator.playFrom(doc.sentences.length - 1);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(narrator.state, NarratorState.idle);
    expect(narrator.index, doc.sentences.length - 1);
  });

  testWidgets('Mimic mode reads, and reading advances the saved position',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('grimmic_narr');
    final library = Library(root);
    await library.load();
    final settings = await Settings.load(root);
    settings.readerMode = 'mimic';
    settings.voice = 'Fake Voice';
    final book = await library.addBook(File('test/fixtures/book.epub'),
        title: 'Oz', author: 'Baum');
    final engine = FakeTts();

    await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(
            settings: settings,
            library: library,
            book: book,
            engine: engine)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // the voice was configured from settings before anything was said
    expect(engine.voice, 'Fake Voice');

    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(engine.spoken, isNotEmpty, reason: 'play said nothing');

    // let it walk a few sentences — the between-sentence beats are real
    // seconds, but pump drives a fake clock, so this costs nothing
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(engine.spoken.length, greaterThan(1),
        reason: 'narration did not advance');
    expect(book.position, greaterThan(0),
        reason: 'listening did not move the reading position');

    root.deleteSync(recursive: true);
  });

  group('Grimoire is a book, and books do not talk', () {
    late Directory root;
    late Library library;
    late Settings settings;
    late Book book;
    late FakeTts engine;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('grimmic_mode');
      library = Library(root);
      await library.load();
      settings = await Settings.load(root);
      settings.voice = 'Fake Voice';
      book = await library.addBook(File('test/fixtures/book.epub'),
          title: 'Oz', author: 'Baum');
      engine = FakeTts();
    });
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
          home: ReaderScreen(
              settings: settings,
              library: library,
              book: book,
              engine: engine)));
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }

    testWidgets('changing to Grimoire stops a reading in progress',
        (tester) async {
      settings.readerMode = 'mimic';
      await open(tester);

      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(engine.spoken, isNotEmpty, reason: 'nothing was being read');
      final saidByNow = engine.spoken.length;

      // the mode button carries the CURRENT mode's name
      await tester.tap(find.byTooltip('Mimic'));
      await tester.pumpAndSettle();

      // it went quiet, and stayed quiet
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(engine.spoken.length, saidByNow,
          reason: 'the book carried on reading under the silent page');
    });

    testWidgets('Grimoire has no transport, and Mimic does', (tester) async {
      settings.readerMode = 'grimoire';
      await open(tester);

      expect(find.byIcon(Icons.play_arrow), findsNothing,
          reason: 'a page offered to read itself aloud');
      expect(find.byIcon(Icons.skip_next), findsNothing);
      expect(find.byIcon(Icons.skip_previous), findsNothing);

      await tester.tap(find.byTooltip('Grimoire'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.play_arrow), findsOneWidget,
          reason: 'Mimic lost its transport');
    });

    testWidgets('the long press offers Read from here only in Mimic',
        (tester) async {
      settings.readerMode = 'grimoire';
      await open(tester);
      final size = tester.getSize(find.byType(Scaffold));
      // right of centre: this book has pictures, and they take the left
      final spot = Offset(size.width * 0.75, size.height * 0.35);

      await tester.longPressAt(spot);
      await tester.pumpAndSettle();
      expect(find.text('Read from here'), findsNothing,
          reason: 'the page offered to start talking');
      expect(find.text('Highlight'), findsOneWidget);
      Navigator.of(tester.element(find.text('Highlight'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Grimoire'));
      await tester.pumpAndSettle();
      await tester.longPressAt(spot);
      await tester.pumpAndSettle();
      expect(find.text('Read from here'), findsOneWidget,
          reason: 'Mimic lost the quickest way to start reading');
    });
  });
}
