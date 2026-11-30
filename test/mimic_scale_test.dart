/// Mimic mode has to survive a real novel.
///
/// The first version built every sentence of the book as inline spans in a
/// single paragraph, and the word-follow sweep rebuilt it fourteen times a
/// second. On a tablet that blocked the UI thread for twelve seconds and
/// the app looked frozen. Every existing test passed, because a test
/// document is three sentences long — so these use the real book.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/reader_screen.dart';

/// A voice that says nothing and never finishes, so the reader sits in
/// Mimic mode with a live sweep running.
class SilentTts implements TtsEngine {
  @override
  Future<void> init() async {}
  @override
  Future<List<String>> voices() async => const ['Silent'];
  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {}
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stop() async {}
  @override
  void onRange(void Function(int, int) cb) {}
  @override
  void onDone(void Function() cb) {}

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
  void onError(void Function(String) cb) {}
}

void main() {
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

  late Directory root;
  late Library library;
  late Settings settings;
  late Book book;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('grimmic_mimic');
    library = Library(root);
    await library.load();
    settings = await Settings.load(root);
    settings.theme = 'ink';
    settings.font = 'Georgia';
    settings.fontSize = 19;
    settings.readerMode = 'mimic';
    book = await library.addBook(File('test/fixtures/book.epub'));
  });
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('the fixture really is big enough to be a fair test', () {
    final doc = parseDocument(loadEpub(File('test/fixtures/book.epub')));
    expect(doc.sentences.length, greaterThan(1500));
    expect(doc.display.length, greaterThan(150000));
  });

  testWidgets('Mimic never builds the whole book as one paragraph',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ReaderScreen(
          settings: settings,
          library: library,
          book: book,
          engine: SilentTts()),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // Whatever is on screen, no single paragraph may carry a large slice of
    // the book. This is the check that the old version failed.
    var biggest = 0;
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      final len = t.textSpan?.toPlainText().length ?? t.data?.length ?? 0;
      if (len > biggest) biggest = len;
    }
    expect(biggest, greaterThan(0), reason: 'nothing was rendered at all');
    expect(biggest, lessThan(20000),
        reason: 'a single Text holds $biggest characters — the whole book '
            'is being laid out in one paragraph');
  });

  testWidgets('only a handful of paragraphs exist at a time', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ReaderScreen(
          settings: settings,
          library: library,
          book: book,
          engine: SilentTts()),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    final doc = parseDocument(loadEpub(File('test/fixtures/book.epub')));
    final blocks =
        doc.sentences.map((s) => s.block).toSet().length;
    final rendered = tester.widgetList<Text>(find.byType(Text)).length;
    expect(blocks, greaterThan(200), reason: 'only $blocks blocks in the book');
    expect(rendered, lessThan(80),
        reason: '$rendered Text widgets built for a $blocks-block book — '
            'the list is not building lazily');
  });
}
