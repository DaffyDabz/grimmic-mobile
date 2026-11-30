/// Highlights and notes: the span maths, and the pen driving the real
/// reader against the real book.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/highlight_text.dart';
import 'package:grimmic/ui/reader_screen.dart';
import 'package:grimmic/ui/theme.dart';

const _style = TextStyle(fontFamily: 'Georgia', fontSize: 19);
final _theme = themes['ink']!;

/// Everything the spans would draw, concatenated.
String _drawn(List<InlineSpan> spans) {
  final b = StringBuffer();
  for (final s in spans) {
    if (s is TextSpan) b.write(s.text ?? '');
  }
  return b.toString();
}

Highlight _hl(int a, int b) =>
    Highlight(start: a, end: b, preview: '', ts: 0);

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

  group('span building', () {
    const text = 'Zero one two three four five six seven eight nine ten.';

    test('with no highlights the slice is drawn once, unchanged', () {
      final spans = highlightedSpans(
        display: text,
        start: 5,
        end: 20,
        highlights: const [],
        style: _style,
        theme: _theme,
      );
      expect(_drawn(spans), text.substring(5, 20));
    });

    test('a highlight tints only its own characters', () {
      final spans = highlightedSpans(
        display: text,
        start: 0,
        end: text.length,
        highlights: [_hl(5, 12)],
        style: _style,
        theme: _theme,
      );
      expect(_drawn(spans), text, reason: 'text was lost or duplicated');
      final tinted = spans
          .whereType<TextSpan>()
          .where((s) => s.style?.backgroundColor == _theme.userHlBg)
          .map((s) => s.text)
          .join();
      expect(tinted, text.substring(5, 12));
    });

    test('a highlight across a page break paints on both pages', () {
      // the highlight runs 10..40; the break is at 25
      final left = highlightedSpans(
          display: text, start: 0, end: 25, highlights: [_hl(10, 40)],
          style: _style, theme: _theme);
      final right = highlightedSpans(
          display: text, start: 25, end: text.length,
          highlights: [_hl(10, 40)], style: _style, theme: _theme);

      String tint(List<InlineSpan> s) => s
          .whereType<TextSpan>()
          .where((x) => x.style?.backgroundColor == _theme.userHlBg)
          .map((x) => x.text)
          .join();

      expect(tint(left), text.substring(10, 25));
      expect(tint(right), text.substring(25, 40));
      // and neither page grew or shrank
      expect(_drawn(left), text.substring(0, 25));
      expect(_drawn(right), text.substring(25));
    });

    test('a highlight entirely off this page changes nothing', () {
      final spans = highlightedSpans(
          display: text, start: 0, end: 10, highlights: [_hl(30, 40)],
          style: _style, theme: _theme);
      expect(_drawn(spans), text.substring(0, 10));
      expect(
          spans.whereType<TextSpan>().any(
              (s) => s.style?.backgroundColor == _theme.userHlBg),
          isFalse);
    });

    test('overlapping highlights do not duplicate the text', () {
      final spans = highlightedSpans(
        display: text,
        start: 0,
        end: text.length,
        highlights: [_hl(5, 20), _hl(12, 30), _hl(28, 35)],
        style: _style,
        theme: _theme,
      );
      expect(_drawn(spans), text);
    });

    test('unsorted highlights are still drawn in order', () {
      final spans = highlightedSpans(
        display: text,
        start: 0,
        end: text.length,
        highlights: [_hl(30, 35), _hl(5, 10)],
        style: _style,
        theme: _theme,
      );
      expect(_drawn(spans), text);
    });
  });

  group('against the real book', () {
    late Document doc;
    setUpAll(() {
      doc = parseDocument(loadEpub(File('test/fixtures/book.epub')));
    });

    test('sentenceAt agrees with a linear scan', () {
      for (var i = 0; i < doc.sentences.length; i += 37) {
        final s = doc.sentences[i];
        expect(doc.sentenceAt(s.start), i);
        if (s.end > s.start + 1) {
          expect(doc.sentenceAt(s.start + 1), i);
        }
      }
      expect(doc.sentenceAt(-5), 0, reason: 'before the first sentence');
      expect(doc.sentenceAt(doc.display.length + 99),
          doc.sentences.length - 1);
    });

    test('every sentence highlighted redraws the book exactly', () {
      // highlight a scattering of sentences, then rebuild the whole display
      // from the spans and demand it match character for character
      final hls = <Highlight>[];
      for (var i = 3; i < doc.sentences.length; i += 11) {
        final s = doc.sentences[i];
        hls.add(Highlight(
            start: s.start, end: s.end, preview: s.text, ts: 0));
      }
      final spans = highlightedSpans(
        display: doc.display,
        start: 0,
        end: doc.display.length,
        highlights: hls,
        style: _style,
        theme: _theme,
        doc: doc,
      );
      expect(_drawn(spans), doc.display);
    });

    test('headings stay bold when a highlight sits beside them', () {
      final heading = doc.sentences.indexWhere((s) => s.isHeading);
      expect(heading, greaterThanOrEqualTo(0));
      final h = doc.sentences[heading];
      final spans = highlightedSpans(
        display: doc.display,
        start: (h.start - 200).clamp(0, doc.display.length),
        end: (h.end + 200).clamp(0, doc.display.length),
        highlights: const [],
        style: _style,
        theme: _theme,
        doc: doc,
      );
      final bold = spans
          .whereType<TextSpan>()
          .where((s) => s.style?.fontWeight == FontWeight.bold)
          .map((s) => s.text)
          .join();
      expect(bold, contains(h.text.trim()));
    });
  });

  group('annotating in the reader', () {
    late Directory root;
    late Library library;
    late Settings settings;
    late Book book;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('grimmic_hl');
      library = Library(root);
      await library.load();
      settings = await Settings.load(root);
      settings.theme = 'ink';
      settings.font = 'Georgia';
      settings.fontSize = 19;
      book = await library.addBook(File('test/fixtures/book.epub'),
          title: 'Oz', author: 'L. Frank Baum');
    });
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> openReader(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
          home: ReaderScreen(
              settings: settings, library: library, book: book)));
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }

    /// Press and hold a spot on the page, then choose [action] from the
    /// sheet that comes up. This is the only way to annotate now: the pen
    /// and bookmark buttons are gone from the bar.
    Future<void> hold(WidgetTester tester, Offset spot, String action) async {
      await tester.longPressAt(spot);
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    testWidgets('a long press marks a sentence and it survives a reload',
        (tester) async {
      await openReader(tester);
      expect(library.highlightsFor(book.id), isEmpty);

      final size = tester.getSize(find.byType(Scaffold));
      await tester.longPressAt(Offset(size.width * 0.5, size.height * 0.35));
      await tester.pumpAndSettle();

      // the three that replaced the two bar buttons
      expect(find.text('Highlight'), findsOneWidget);
      expect(find.text('Note'), findsOneWidget);
      expect(find.text('Bookmark'), findsOneWidget);

      await tester.tap(find.text('Highlight'));
      await tester.pumpAndSettle();

      final marks = library.highlightsFor(book.id);
      expect(marks, hasLength(1), reason: 'the long press did not mark');
      expect(marks.first.end, greaterThan(marks.first.start));
      expect(marks.first.preview, isNotEmpty);

      // and it is on disk
      final reopened = Library(root);
      await reopened.load();
      expect(reopened.highlightsFor(book.id), hasLength(1));
      expect(reopened.highlightsFor(book.id).first.start, marks.first.start);
    });

    testWidgets('marking never turns the page', (tester) async {
      await openReader(tester);
      String page() =>
          tester.widget<Text>(find.textContaining('page ')).data!;
      final before = page();

      final size = tester.getSize(find.byType(Scaffold));
      // the far right edge: a TAP there turns forward, a hold must not
      await hold(tester, Offset(size.width * 0.92, size.height * 0.4),
          'Highlight');

      expect(library.highlightsFor(book.id), hasLength(1));
      expect(page(), before, reason: 'marking moved the reader');
    });

    testWidgets('holding a marked sentence offers its note, not a second mark',
        (tester) async {
      await openReader(tester);
      final size = tester.getSize(find.byType(Scaffold));
      final spot = Offset(size.width * 0.5, size.height * 0.35);
      await hold(tester, spot, 'Highlight');
      expect(library.highlightsFor(book.id), hasLength(1));

      // same spot again: it knows there is already a mark here
      await tester.longPressAt(spot);
      await tester.pumpAndSettle();
      expect(find.text('Unhighlight'), findsOneWidget,
          reason: 'the existing mark was not recognised');
      expect(find.text('Highlight'), findsNothing);

      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'remember this');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(library.highlightsFor(book.id), hasLength(1),
          reason: 'a second highlight was made over the first');
      expect(library.highlightsFor(book.id).first.note, 'remember this');
    });

    testWidgets('marking a sentence does not move where the next press lands',
        (tester) async {
      await openReader(tester);
      final size = tester.getSize(find.byType(Scaffold));

      // mark three sentences, then press each of those spots again.
      // Highlight spans re-shape the text, so if the hit-test measured them
      // the second press would drift onto a different sentence and mark it.
      for (final y in [0.30, 0.45, 0.60]) {
        await hold(tester, Offset(size.width * 0.5, size.height * y),
            'Highlight');
      }
      final marked = library.highlightsFor(book.id).length;
      expect(marked, greaterThanOrEqualTo(1));

      for (final y in [0.30, 0.45, 0.60]) {
        await tester.longPressAt(Offset(size.width * 0.5, size.height * y));
        await tester.pumpAndSettle();
        expect(find.text('Unhighlight'), findsOneWidget,
            reason: 'the press at $y resolved to a different sentence');
        Navigator.of(tester.element(find.text('Unhighlight'))).pop();
        await tester.pumpAndSettle();
      }
      expect(library.highlightsFor(book.id).length, marked);
    });

    testWidgets('the contents sheet lists notes and bookmarks',
        (tester) async {
      await openReader(tester);
      final size = tester.getSize(find.byType(Scaffold));
      // one highlight, one bookmark — both from the same gesture
      await hold(tester, Offset(size.width * 0.5, size.height * 0.3),
          'Highlight');
      await hold(tester, Offset(size.width * 0.5, size.height * 0.3),
          'Bookmark');
      // let the "Bookmarked" snackbar clear — it sits over the bar
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Contents, notes and search'));
      await tester.pumpAndSettle();
      expect(find.text('Notes (1)'), findsOneWidget);
      expect(find.text('Marks (1)'), findsOneWidget);

      await tester.tap(find.text('Notes (1)'));
      await tester.pumpAndSettle();
      // the quoted tile, not the same words showing on the page behind
      final preview = library.highlightsFor(book.id).first.preview;
      expect(find.text('“$preview”'), findsOneWidget);

      // removing it from the list removes it from the library
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(library.highlightsFor(book.id), isEmpty);
      expect(find.text('No notes yet.\nPress and hold a sentence.'),
          findsOneWidget);
    });

    testWidgets('a note jumps the reader to its page', (tester) async {
      await openReader(tester);
      String page() =>
          tester.widget<Text>(find.textContaining('page ')).data!;

      // walk a few pages in, mark there, come back to the start
      final size = tester.getSize(find.byType(Scaffold));
      for (var i = 0; i < 8; i++) {
        await tester.tapAt(Offset(size.width * 0.92, size.height * 0.5));
        await tester.pumpAndSettle();
      }
      final deep = page();
      await hold(tester, Offset(size.width * 0.5, size.height * 0.35),
          'Highlight');

      for (var i = 0; i < 8; i++) {
        await tester.tapAt(Offset(size.width * 0.08, size.height * 0.5));
        await tester.pumpAndSettle();
      }
      expect(page(), isNot(deep));

      await tester.tap(find.byTooltip('Contents, notes and search'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notes (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ListTile).first);
      await tester.pumpAndSettle();

      // the jump goes to where the marked sentence BEGINS, which is the page
      // before when the sentence straddles the break
      int number(String s) =>
          int.parse(RegExp(r'page (\d+)').firstMatch(s)!.group(1)!);
      expect((number(page()) - number(deep)).abs(), lessThanOrEqualTo(1),
          reason: 'the note did not take us back: ${page()} vs $deep');
    });
  });
}
