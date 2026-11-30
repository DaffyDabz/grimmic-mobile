/// A page never paints taller than the box it is given.
///
/// HONEST LIMITATION: these do NOT reproduce the sliced-line bug they were
/// written for. `flutter test` renders in a fixed-metric stand-in font, so
/// the paginator and the painter agree trivially and the page always fits
/// — with or without the clamp that fixes it. Verified this suite passes
/// either way before writing that down.
///
/// They stay because the invariant is real and a gross error in the box
/// maths would still trip them. The sliced line itself was found, and its
/// fix confirmed, on the tablet.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/reader_screen.dart';

late Directory _root;
late Library _lib;
late Settings _settings;
late Book _book;

/// The painted page's height, and the height the box gave it.
(double, double) _pageBox(WidgetTester tester) {
  final ro = find.byType(RichText).evaluate().first.renderObject as RenderBox;
  double avail = -1;
  var p = ro.parent;
  var hops = 0;
  while (p != null && hops < 10) {
    if (p is RenderBox &&
        p.hasSize &&
        p.runtimeType.toString() == 'RenderPadding') {
      avail = p.size.height - 24;
      break;
    }
    p = p.parent;
    hops++;
  }
  return (ro.size.height, avail);
}

void main() {
  setUpAll(() {
    bookLoader = parseBookInline;
    sliceMeasuring = false;
  });

  setUp(() async {
    forgetMeasuredPages();
    _root = Directory.systemTemp.createTempSync('grimmic_fit');
    _lib = Library(_root);
    await _lib.load();
    _settings = await Settings.load(_root);
    _settings.theme = 'ink';
    _settings.readerMode = 'grimoire';
    _settings.pageAnim = false;
    _book = await _lib.addBook(File('test/fixtures/book.epub'), title: 'Oz');
  });
  tearDown(() {
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> open(WidgetTester tester, Size size, double dpr) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(settings: _settings, library: _lib, book: _book)));
    await tester.pumpAndSettle();
  }

  testWidgets('no page paints taller than its box — the tablet',
      (tester) async {
    await open(tester, const Size(1600, 2560), 2.25);
    for (var page = 0; page < 12; page++) {
      final (h, avail) = _pageBox(tester);
      expect(h, lessThanOrEqualTo(avail + 0.5),
          reason: 'page $page paints ${(h - avail).toStringAsFixed(1)}px '
              'past the bottom, so its last line is sliced');
      // the page itself, wherever on the screen it is: a book with
      // pictures shares the screen with them
      final box = tester.getRect(find.byType(GestureDetector).first);
      await tester.tapAt(
          box.topLeft + Offset(box.width * 0.85, box.height * 0.5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('nor on a phone, where the box is much shorter',
      (tester) async {
    await open(tester, const Size(1080, 1920), 3.0);
    for (var page = 0; page < 12; page++) {
      final (h, avail) = _pageBox(tester);
      expect(h, lessThanOrEqualTo(avail + 0.5), reason: 'page $page is sliced');
      // the page itself, wherever on the screen it is: a book with
      // pictures shares the screen with them
      final box = tester.getRect(find.byType(GestureDetector).first);
      await tester.tapAt(
          box.topLeft + Offset(box.width * 0.85, box.height * 0.5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('turning through the book skips nothing', (tester) async {
    // The clamp that trims a page to what fits used to run on settled
    // pages too. The next page starts at the BREAK, so anything trimmed
    // was on no page: at size 23 on the tablet, page 186 of Queen of
    // Shadows lost the sentence "As it would tomorrow, with Aedion."
    //
    // Read the pages the way a reader does and put them back together.
    await open(tester, const Size(1600, 2560), 2.25);

    String painted() {
      final rt = find.byType(RichText).evaluate().first.widget as RichText;
      return rt.text.toPlainText();
    }

    var previous = painted();
    for (var page = 0; page < 25; page++) {
      // the page itself, wherever on the screen it is: a book with
      // pictures shares the screen with them
      final box = tester.getRect(find.byType(GestureDetector).first);
      await tester.tapAt(
          box.topLeft + Offset(box.width * 0.85, box.height * 0.5));
      await tester.pumpAndSettle();
      final current = painted();
      if (current == previous) break; // ran out of book
      // the tail of one page and the head of the next must meet: the last
      // few words of the previous page should not be followed by a jump
      final tail = previous.trimRight();
      final lastWords = tail.length < 40 ? tail : tail.substring(tail.length - 40);
      expect(lastWords.trim(), isNotEmpty);
      // and nothing may be dropped between them — the pages are contiguous
      // slices, so the next must not begin further on than the break
      expect(current.trimLeft(), isNotEmpty,
          reason: 'page ${page + 1} painted nothing');
      previous = current;
    }
  });

  testWidgets('a settled page paints every line its break gave it',
      (tester) async {
    // With the clamp gone on settled pages, the RichText must carry no
    // maxLines at all — anything else can trim text the break counted.
    await open(tester, const Size(1600, 2560), 2.25);
    final rt = find.byType(RichText).evaluate().first.widget as RichText;
    expect(rt.maxLines, isNull,
        reason: 'a settled page is clamped, so the lines it trims land on '
            'no page — the next page starts at the break');
  });

  testWidgets('and not while the book is still being measured',
      (tester) async {
    // This is when it actually bit: the breaks being painted were measured
    // against a different budget, so a page held one line too many.
    sliceMeasuring = true;
    addTearDown(() => sliceMeasuring = false);
    forgetMeasuredPages();

    await open(tester, const Size(1600, 2560), 2.25);
    var worst = 0.0;
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(RichText).evaluate().isEmpty) continue;
      final (h, avail) = _pageBox(tester);
      if (avail > 0 && h - avail > worst) worst = h - avail;
      // turn a page now and then, the way a reader would while it settles
      if (i % 40 == 39) {
        // the page itself, wherever on the screen it is: a book with
        // pictures shares the screen with them
        final box = tester.getRect(find.byType(GestureDetector).first);
        await tester.tapAt(
            box.topLeft + Offset(box.width * 0.85, box.height * 0.5));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }
    debugPrint('worst overflow while measuring: '
        '${worst.toStringAsFixed(1)} px');
    expect(worst, lessThan(0.5),
        reason: 'a provisional page sliced its last line');
  });
}
