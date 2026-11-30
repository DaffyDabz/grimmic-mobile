/// Drive the real screens against the real book: does it render, does
/// tapping turn pages, does the position survive.
library;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/reader_screen.dart';
import 'package:grimmic/ui/shelf_screen.dart';
import 'package:path/path.dart' as p;

late Directory _root;
late Library _library;
late Settings _settings;
late Book _book;

Future<void> _setUpLibrary() async {
  _root = Directory.systemTemp.createTempSync('grimmic_test');
  _library = Library(_root);
  await _library.load();
  _settings = await Settings.load(_root);
  _settings.theme = 'ink';
  _settings.font = 'Georgia';
  _settings.fontSize = 19;
  _book = await _library.addBook(File('test/fixtures/book.epub'),
      title: 'The Wonderful Wizard of Oz', author: 'L. Frank Baum');
}

Widget _wrap(Widget child) => MaterialApp(home: child);

void main() {
  // A widget test drives a fake clock and can never see a real isolate
  // finish, so parse on this one.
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

  setUp(_setUpLibrary);
  tearDown(() {
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('the shelf shows the book on a shelf', (tester) async {
    await tester.pumpWidget(
        _wrap(ShelfScreen(settings: _settings, library: _library)));
    await tester.pumpAndSettle();

    expect(find.text('Library'), findsOneWidget);
    expect(find.text('The Wonderful Wizard of Oz'), findsWidgets);
    expect(find.text('L. Frank Baum'), findsWidgets);
    // an unopened book belongs on Want to Read
    expect(find.text('Want to Read'), findsOneWidget);
  });

  testWidgets('the reader renders a page of the real book', (tester) async {
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // the page readout proves pagination ran over the whole book
    final readout = find.textContaining('page ');
    expect(readout, findsOneWidget);
    final label = tester.widget<Text>(readout).data!;
    final pages = int.parse(RegExp(r'of (\d+)').firstMatch(label)!.group(1)!);
    expect(pages, greaterThan(100), reason: 'only $pages pages for a novel');
  });

  testWidgets('a Gutenberg title block is skipped, not read out',
      (tester) async {
    // The shape of a real Gutenberg epub: every metadata line is itself a
    // heading, which defeated the "heading with body text after it" rule and
    // left the reader staring at the credits page.
    final doc = parseDocument('''
## The Project Gutenberg eBook of Something

## Title : Something

## Author : A Writer

## Language : English

Credits : Some Volunteer and the Online Distributed Proofreading Team.

PREFACE. List of Illustrations. Chapter: I., II., III., IV., V.

## CHAPTER I.

It is a truth universally acknowledged, that a single man in possession
of a good fortune, must be in want of a wife. However little known the
feelings or views of such a man may be on his first entering a
neighbourhood, this truth is so well fixed in the minds of the
surrounding families, that he is considered as the rightful property of
some one or other of their daughters.
''');
    final at = contentStartSentence(doc);
    expect(at, greaterThan(0), reason: 'the front matter was not skipped');
    expect(doc.sentences[at].text.toUpperCase(), contains('CHAPTER I'),
        reason: 'landed on ${doc.sentences[at].text}');
  });

  test('a chapter heading is recognised in its usual disguises', () {
    for (final head in [
      'CHAPTER I.',
      'Chapter 1',
      'chapter one',
      'Part Two',
      'BOOK III',
      'XIV.',
      '7',
    ]) {
      final doc = parseDocument('## Front Matter\n\nsome credits here\n\n'
          '## $head\n\n${'Real prose follows here and runs on. ' * 40}');
      final at = contentStartSentence(doc);
      expect(doc.sentences[at].text.trim(), head,
          reason: '"$head" was not taken for a chapter heading');
    }
  });

  test('a book that begins on chapter one opens on chapter one', () {
    // The books made from scans start straight on their first chapter. The
    // skip rules never answer sentence 0, so they opened on chapter two.
    final prose = 'Real prose follows here and runs on. ' * 40;
    for (final heads in [
      ['Chapter 1', 'Chapter 2'],
      ['A Storm Breaks', 'The Population Shrinks'],
    ]) {
      final doc = parseDocument(
          '## ${heads[0]}\n\n$prose\n\n## ${heads[1]}\n\n$prose\n\n$prose');
      expect(contentStartSentence(doc), 0,
          reason: 'opened past "${heads[0]}"');
    }
  });

  test('a title line above the first chapter is still skipped', () {
    final prose = 'Real prose follows here and runs on. ' * 40;
    final doc = parseDocument(
        '## A Book\n\n$prose\n\n## Chapter 1\n\n$prose\n\n$prose\n\n$prose');
    final at = contentStartSentence(doc);
    expect(doc.sentences[at].text.trim(), 'Chapter 1');
  });

  testWidgets('a fresh book opens past the front matter, and stays put',
      (tester) async {
    _settings.skipFrontMatter = true;
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    expect(_book.position, greaterThan(0),
        reason: 'the front matter was not skipped');
    final opened = _book.position;

    // reopening must resume where we were, not skip again
    await tester.pumpWidget(_wrap(const SizedBox()));
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(_book.position, opened);
  });

  testWidgets('with the setting off a book opens at its very first page',
      (tester) async {
    _settings.skipFrontMatter = false;
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    expect(_book.position, 0);
    expect(find.textContaining('page 1 of'), findsOneWidget);
  });

  testWidgets('turning the page animates, and the setting turns it off',
      (tester) async {
    _settings.skipFrontMatter = false;
    _settings.pageAnim = true;
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // the page bodies are the only keyed Text widgets in the reader
    int pagesOnScreen() => tester
        .widgetList<Text>(find.byType(Text))
        .where((w) => w.key is ValueKey<int>)
        .length;

    final size = tester.getSize(find.byType(Scaffold));
    expect(pagesOnScreen(), 1, reason: 'at rest only one page shows');

    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pump(); // start the transition
    await tester.pump(const Duration(milliseconds: 90));
    expect(pagesOnScreen(), 2,
        reason: 'mid-turn the leaving page should still be on screen');
    await tester.pumpAndSettle();
    expect(pagesOnScreen(), 1, reason: 'the old page never left');

    _settings.update((s) => s.pageAnim = false);
    // the settings write is debounced; let it land
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(pagesOnScreen(), 1,
        reason: 'the page still animated with the setting off');
    await tester.pumpAndSettle();
  });

  testWidgets('tapping the right edge turns the page, the left goes back',
      (tester) async {
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    String pageLabel() => tester
        .widget<Text>(find.textContaining('page '))
        .data!;

    final first = pageLabel();
    final size = tester.getSize(find.byType(Scaffold));

    // tap the right edge: forward
    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    final second = pageLabel();
    expect(second, isNot(first), reason: 'right-edge tap did not turn');

    // tap the left edge: back to where we were
    await tester.tapAt(Offset(size.width * 0.06, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(pageLabel(), first, reason: 'left-edge tap did not return');
  });

  testWidgets('reading position is remembered in the library', (tester) async {
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    final size = tester.getSize(find.byType(Scaffold));
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    expect(_book.position, greaterThan(0),
        reason: 'position never advanced');
    expect(_book.furthest, greaterThanOrEqualTo(_book.position),
        reason: 'furthest marker fell behind the position');

    // the index write is debounced, so let it settle
    await tester.pump(const Duration(seconds: 2));

    // and it is on disk, not just in memory
    final reopened = Library(_root);
    await reopened.load();
    expect(reopened.byId(_book.id)!.position, _book.position);
  });

  testWidgets('a bigger font keeps you on the same words', (tester) async {
    await tester.pumpWidget(_wrap(ReaderScreen(
        settings: _settings, library: _library, book: _book)));
    await tester.pumpAndSettle(const Duration(seconds: 5));

    final size = tester.getSize(find.byType(Scaffold));
    for (var i = 0; i < 6; i++) {
      await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    final before = _book.position;

    _settings.update((s) => s.fontSize = 26);
    // the settings write is debounced; let it land
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // re-paginating must not throw the reader somewhere else
    expect((_book.position - before).abs(), lessThan(6),
        reason: 'changing the font size moved the reader from $before '
            'to ${_book.position}');
  });

  test('library.json lands where the desktop would put it', () async {
    expect(p.basename(_library.indexFile.path), 'library.json');
    expect(_library.indexFile.existsSync(), isTrue);
  });
}
