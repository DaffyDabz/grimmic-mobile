/// The invariants the desktop spent eight rounds discovering, asserted here
/// before a single page is ever drawn.
library;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/paginator.dart';
import 'package:grimmic/core/textproc.dart';
import 'dart:io';

const style = TextStyle(fontSize: 19, height: 1.5, fontFamily: 'Georgia');

String buildText(int paragraphs) => List.generate(
    paragraphs,
    (i) => 'Paragraph $i runs on with a good many words in it so that it '
        'wraps over several display lines inside the reading column and '
        'exercises the page boundary properly.').join('\n\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pages cover the document exactly once, in order', () {
    final text = buildText(200);
    final pg = paginate(text: text, style: style, page: const Size(360, 640));

    expect(pg.breaks.first, 0);
    for (var i = 1; i < pg.breaks.length; i++) {
      expect(pg.breaks[i], greaterThan(pg.breaks[i - 1]),
          reason: 'page $i does not advance');
    }
    // walking the pages reconstructs the book: no gap, no repeat
    final buf = StringBuffer();
    for (var i = 0; i < pg.pageCount; i++) {
      final (a, b) = pg.rangeFor(i, text.length);
      buf.write(text.substring(a, b));
    }
    expect(buf.toString(), text);
  });

  test('forward and backward agree — pageOf inverts rangeFor', () {
    final text = buildText(150);
    final pg = paginate(text: text, style: style, page: const Size(380, 700));
    for (var i = 0; i < pg.pageCount; i++) {
      final (a, _) = pg.rangeFor(i, text.length);
      expect(pg.pageOf(a), i, reason: 'page $i does not round-trip');
    }
  });

  test('no page can end on a sliced line', () {
    const page = Size(360, 645);
    final lh = lineHeightFor(style, page.width);
    final usable = snapHeight(page.height, lh);
    expect(usable, lessThanOrEqualTo(page.height));
    expect((usable / lh - (usable / lh).round()).abs(), lessThan(0.001),
        reason: 'usable height is not a whole number of lines');
  });

  test('every page actually fits the page box', () {
    final text = buildText(120);
    const page = Size(360, 640);
    final pg = paginate(text: text, style: style, page: page);
    final lh = lineHeightFor(style, page.width);
    final usable = snapHeight(page.height, lh);

    for (var i = 0; i < pg.pageCount; i++) {
      final (a, b) = pg.rangeFor(i, text.length);
      final tp = TextPainter(
        text: TextSpan(text: text.substring(a, b), style: style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: page.width);
      expect(tp.height, lessThanOrEqualTo(usable + 1),
          reason: 'page $i overflows its box (${tp.height} > $usable)');
    }
  });

  test('pagination is deterministic — same inputs, same breaks', () {
    final text = buildText(100);
    const page = Size(340, 600);
    final a = paginate(text: text, style: style, page: page);
    final b = paginate(text: text, style: style, page: page);
    expect(a.breaks, b.breaks);
    expect(a.signature, b.signature);
  });

  test('a bigger font makes fewer, not broken, pages', () {
    final text = buildText(100);
    const page = Size(360, 640);
    final small = paginate(text: text, style: style, page: page);
    final big = paginate(
        text: text,
        style: style.copyWith(fontSize: 28),
        page: page);
    expect(big.pageCount, greaterThan(small.pageCount));
    final buf = StringBuffer();
    for (var i = 0; i < big.pageCount; i++) {
      final (x, y) = big.rangeFor(i, text.length);
      buf.write(text.substring(x, y));
    }
    expect(buf.toString(), text, reason: 'resizing lost or repeated text');
  });

  test('a real book paginates without losing a character', () {
    final epub = File('test/fixtures/book.epub');
    final doc = parseDocument(loadEpub(epub));
    final pg = paginate(
        text: doc.display, style: style, page: const Size(360, 640));
    expect(pg.pageCount, greaterThan(200));
    final buf = StringBuffer();
    for (var i = 0; i < pg.pageCount; i++) {
      final (a, b) = pg.rangeFor(i, doc.display.length);
      buf.write(doc.display.substring(a, b));
    }
    expect(buf.length, doc.display.length);
    expect(buf.toString(), doc.display);
  });
}
