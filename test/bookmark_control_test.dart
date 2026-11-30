/// Bookmarking, after the bar button went away.
///
/// A tap-to-mark button lived in the reader's bar for a while. It is gone
/// — both apps mark a place by pressing and holding the sentence you mean,
/// which is the gesture you are already making to act on that sentence.
/// What matters is that the capability survived the button.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/reader_screen.dart';
import 'package:grimmic/ui/theme.dart';

late Directory _root;
late Library _lib;
late Settings _settings;
late Book _book;

Future<void> _openReader(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
      home: ReaderScreen(settings: _settings, library: _lib, book: _book)));
  await tester.pumpAndSettle();
}

/// Press and hold the page, the way a reader marks a line.
Future<void> _holdThePage(WidgetTester tester) async {
  await tester.longPress(find.byType(GestureDetector).first);
  await tester.pumpAndSettle();
}

/// Does any painted span carry the mark colours?
bool _markPainted(WidgetTester tester, GrimmicTheme t) {
  for (final el in find.byType(RichText).evaluate()) {
    final span = (el.widget as RichText).text;
    var found = false;
    span.visitChildren((s) {
      if (s is TextSpan && s.style?.backgroundColor == t.markBg) found = true;
      return true;
    });
    if (found) return true;
  }
  return false;
}

void main() {
  setUpAll(() {
    bookLoader = parseBookInline;
    sliceMeasuring = false;
  });

  setUp(() async {
    forgetMeasuredPages();
    _root = Directory.systemTemp.createTempSync('grimmic_mark');
    _lib = Library(_root);
    await _lib.load();
    _settings = await Settings.load(_root);
    _settings.theme = 'ink';
    _settings.readerMode = 'grimoire';
    _book = await _lib.addBook(File('test/fixtures/book.epub'),
        title: 'The Wonderful Wizard of Oz', author: 'L. Frank Baum');
  });
  tearDown(() {
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('holding a line offers to bookmark it', (tester) async {
    await _openReader(tester);
    await _holdThePage(tester);

    expect(find.text('Bookmark'), findsOneWidget,
        reason: 'the hold sheet is the only route to a bookmark now');
  });

  testWidgets('and taking it saves the place', (tester) async {
    await _openReader(tester);
    expect(_lib.marksFor(_book.id), isEmpty);

    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    expect(_lib.marksFor(_book.id), hasLength(1));
  });

  testWidgets('the mark survives the book being reopened', (tester) async {
    await _openReader(tester);
    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    final again = Library(_root);
    await again.load();
    expect(again.marksFor(_book.id), hasLength(1));
  });

  testWidgets('and it is listed under the contents', (tester) async {
    await _openReader(tester);
    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    // the "Bookmarked" snackbar lands over the bar; let it go first
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    expect(find.textContaining('Marks (1)'), findsOneWidget);
  });

  testWidgets('the mark is painted in Mimic too, not only on a page',
      (tester) async {
    // Grimoire drew it through the page painter; Mimic had never been told
    // the mark existed, so bookmarking while listening moved something you
    // could not see.
    _settings.readerMode = 'mimic';
    await _openReader(tester);
    final t = themeByName(_settings.theme);
    expect(_markPainted(tester, t), isFalse,
        reason: 'nothing is bookmarked yet');

    _book.furthest = 2;
    await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(settings: _settings, library: _lib, book: _book)));
    await tester.pumpAndSettle();

    expect(_markPainted(tester, t), isTrue,
        reason: 'the bookmarked line should be tinted in Mimic as well');
  });

  testWidgets('and in Grimoire, as it always was', (tester) async {
    _settings.readerMode = 'grimoire';
    _book.furthest = 2;
    await _openReader(tester);
    expect(_markPainted(tester, themeByName(_settings.theme)), isTrue);
  });

  testWidgets('it pins the mark on the page to that line', (tester) async {
    // This is what a bookmark is FOR. It used to add a line to a list and
    // leave the mark on the page exactly where it was, so the one thing
    // bookmarking is for was the one thing it did not do.
    _book.furthest = 0;
    await _openReader(tester);
    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    final marked = _lib.marksFor(_book.id).single.idx;
    expect(_book.furthest, marked,
        reason: 'the mark on the page should be where the bookmark is');
    expect(_book.furthest, greaterThan(0));
  });

  testWidgets('and the pin survives a reload', (tester) async {
    _book.furthest = 0;
    await _openReader(tester);
    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    final again = Library(_root);
    await again.load();
    final book = again.books.single;
    expect(book.furthest, _book.furthest);
    expect(book.furthest, greaterThan(0));
  });

  testWidgets('moving your place BACK asks first', (tester) async {
    // The mark is the progress: the percentage on the shelf, and whether
    // the book counts as finished. Walking it backwards without asking
    // would quietly undo a book somebody had read.
    await _openReader(tester);
    _book.furthest = 4000;
    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();

    expect(find.text('Move your place back?'), findsOneWidget);

    await tester.tap(find.text('Leave it'));
    await tester.pumpAndSettle();
    expect(_book.furthest, 4000, reason: 'declining should change nothing');
    expect(_lib.marksFor(_book.id), isEmpty,
        reason: 'and should not leave a bookmark behind either');
  });

  testWidgets('and moves it when you say so', (tester) async {
    await _openReader(tester);
    _book.furthest = 4000;
    await _holdThePage(tester);
    await tester.tap(find.text('Bookmark'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move it'));
    await tester.pumpAndSettle();

    expect(_book.furthest, lessThan(4000));
    expect(_book.furthest, _lib.marksFor(_book.id).single.idx);
  });
}
