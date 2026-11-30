/// Pagination, painting and hit-testing must all use the SAME span tree.
/// When they did not, chapter-opening pages lost a line and every tap below
/// a heading resolved to the wrong character.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/paginator.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/highlight_text.dart';
import 'package:grimmic/ui/theme.dart';

const _style = TextStyle(fontFamily: 'Georgia', fontSize: 19, height: 1.3);
final _theme = themes['ink']!;
const _page = Size(360, 620);

late Document doc;

TextSpan styled(int a, int b) => TextSpan(
    children: styledSpans(doc.display, a, b, _style, _theme, doc),
    style: _style);

void main() {
  setUpAll(() {
    doc = parseDocument(loadEpub(File('test/fixtures/book.epub')));
  });

  test('the styled tree draws exactly the slice, nothing more or less', () {
    for (final (a, b) in [(0, 500), (2000, 2600), (50000, 50900)]) {
      final drawn = StringBuffer();
      void walk(InlineSpan s) {
        if (s is TextSpan) {
          drawn.write(s.text ?? '');
          s.children?.forEach(walk);
        }
      }

      walk(styled(a, b));
      expect(drawn.toString(), doc.display.substring(a, b));
    }
  });

  test('headings really are laid out taller than body text', () {
    final heading = doc.sentences.indexWhere((s) => s.isHeading);
    expect(heading, greaterThanOrEqualTo(0));
    final h = doc.sentences[heading];

    double heightOf(InlineSpan span) => (TextPainter(
          text: span,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: _page.width))
        .height;

    final flat = heightOf(TextSpan(
        text: doc.display.substring(h.start, h.end), style: _style));
    final rich = heightOf(styled(h.start, h.end));
    expect(rich, greaterThan(flat),
        reason: 'if these matched there would be no bug to fix, and no '
            'reason for pagination to share the tree');
  });

  test('a highlight changes colour, never layout', () {
    // The one assumption the paginator rests on: the tree it measures and
    // the tree that gets painted lay out identically. A tinted run used to
    // be emitted flat, so a heading inside a highlight painted at body size
    // — and the read-so-far marker tints everything behind the reader, so
    // "inside a highlight" is where most headings in a book in progress
    // are. The clamp that trims a page to what fits then trimmed text the
    // page break had already counted, and that text is on no page at all.
    final h = doc.sentences.firstWhere((s) => s.isHeading);
    final a = h.start;
    final b = (h.end + 600).clamp(0, doc.display.length);

    double heightOf(InlineSpan span) => (TextPainter(
          text: span,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: _page.width))
        .height;

    TextSpan painted(List<TintedRange> extra) => TextSpan(
          children: highlightedSpans(
            display: doc.display,
            start: a,
            end: b,
            highlights: const [],
            style: _style,
            theme: _theme,
            doc: doc,
            extra: extra,
          ),
          style: _style,
        );

    final measured = heightOf(styled(a, b));
    check(String what, double got) => expect(got, measured,
        reason: '$what lays out differently from what pagination measured, '
            'so the page clamp trims text that is on no other page');

    check('an untinted page', heightOf(painted(const [])));
    check(
        'a page whose heading is behind the read-so-far marker',
        heightOf(painted([TintedRange(a, b, _theme.markBg, _theme.markFg)])));
    check(
        'a marker ending part way through the heading',
        heightOf(painted(
            [TintedRange(a, a + (h.end - h.start) ~/ 2, _theme.markBg, null)])));
    check(
        'a search hit sitting on the heading',
        heightOf(painted([TintedRange(a + 1, a + 4, _theme.accent, _theme.accentFg)])));
  });

  test('every page fits its box when measured the way it is painted', () {
    final pages = paginate(
        text: doc.display, style: _style, page: _page, spans: styled);
    expect(pages.pageCount, greaterThan(50));

    // Every page must fit its box outright — not "within a line of it".
    // Headings are taller than body lines, so a fixed line height cannot
    // describe where the last whole line ends.
    var checked = 0;
    var sawHeadingPage = false;
    for (var i = 0; i < pages.pageCount; i += 7) {
      final (a, b) = pages.rangeFor(i, doc.display.length);
      final tp = TextPainter(
        text: styled(a, b),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: _page.width);
      expect(tp.height, lessThanOrEqualTo(_page.height),
          reason: 'page $i overflows its box once headings are drawn');
      if (doc.sentences
          .any((s) => s.isHeading && s.start >= a && s.end <= b)) {
        sawHeadingPage = true;
      }
      checked++;
    }
    expect(checked, greaterThan(5));
    expect(sawHeadingPage, isTrue,
        reason: 'never checked a page with a heading, which is the case '
            'that breaks');
  });

  test('a real tablet page never overflows its box', () {
    // The geometry of a Galaxy Tab S5e in portrait: 1600x2560 physical at
    // 2x, so 800x1280 logical, minus the bar and the page padding. A line
    // appeared clipped at the bottom of the page on the device, so this
    // measures the case that was actually on screen.
    for (final box in [
      const Size(616, 1140),
      const Size(616, 1100),
      const Size(616, 1163),
      const Size(616, 1080),
    ]) {
      final pages =
          paginate(text: doc.display, style: _style, page: box, spans: styled);
      for (var i = 0; i < pages.pageCount; i += 5) {
        final (a, b) = pages.rangeFor(i, doc.display.length);
        final tp = TextPainter(
          text: styled(a, b),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: box.width);
        expect(tp.height, lessThanOrEqualTo(box.height),
            reason: 'page $i of ${pages.pageCount} overflows a '
                '${box.width}x${box.height} box by '
                '${(tp.height - box.height).toStringAsFixed(1)}px');
      }
    }
  });

  test('no page ends mid-line', () {
    final pages = paginate(
        text: doc.display, style: _style, page: _page, spans: styled);
    for (var i = 0; i < pages.pageCount; i += 11) {
      final (a, b) = pages.rangeFor(i, doc.display.length);
      final tp = TextPainter(
        text: styled(a, b),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: _page.width);
      // the laid-out height is a whole number of the lines it contains,
      // which is only true if the break fell on a line boundary
      final lines = tp.computeLineMetrics();
      final summed =
          lines.fold<double>(0, (acc, l) => acc + l.height);
      expect(summed, closeTo(tp.height, 0.5),
          reason: 'page $i shows a partial line');
    }
  });

  test('pages still reconstruct the book with nothing lost', () {
    final pages = paginate(
        text: doc.display, style: _style, page: _page, spans: styled);
    final rebuilt = StringBuffer();
    for (var i = 0; i < pages.pageCount; i++) {
      final (a, b) = pages.rangeFor(i, doc.display.length);
      rebuilt.write(doc.display.substring(a, b));
    }
    expect(rebuilt.length, doc.display.length);
    expect(rebuilt.toString(), doc.display);
  });

  test('a tap under a heading lands on the character it is over', () {
    // find a page that opens on a heading, so the mis-measure would show
    final pages = paginate(
        text: doc.display, style: _style, page: _page, spans: styled);
    int? target;
    for (var i = 0; i < pages.pageCount; i++) {
      final (a, b) = pages.rangeFor(i, doc.display.length);
      final hasHeading = doc.sentences.any((s) =>
          s.isHeading && s.start >= a && s.end <= b && b - a > 200);
      if (hasHeading) {
        target = i;
        break;
      }
    }
    expect(target, isNotNull, reason: 'no page with a heading to test');
    final (a, b) = pages.rangeFor(target!, doc.display.length);
    final span = styled(a, b);

    // walk down the page asking what is under each point, and ask the same
    // painter where that character sits — they must agree
    final tp = TextPainter(text: span, textDirection: TextDirection.ltr)
      ..layout(maxWidth: _page.width);
    // a tap can land in the leading between two lines, and resolves to the
    // nearer one — so "right" means within a line, not within a pixel
    final slack = lineHeightFor(_style, _page.width);
    var probes = 0;
    for (var y = 4.0; y < tp.height - 4; y += 23) {
      final probe = Offset(_page.width * 0.4, y);
      final at = offsetAtTap(
          local: probe, span: span, start: a, maxWidth: _page.width);
      expect(at, greaterThanOrEqualTo(a));
      expect(at, lessThanOrEqualTo(b));
      final box = tp.getBoxesForSelection(TextSelection(
          baseOffset: at - a, extentOffset: (at - a + 1).clamp(0, b - a)));
      if (box.isEmpty) continue;
      probes++;
      expect(box.first.top, lessThanOrEqualTo(y + slack),
          reason: 'the character found at y=$y is drawn a line or more '
              'below the tap');
      expect(box.first.bottom, greaterThanOrEqualTo(y - slack),
          reason: 'the character found at y=$y is drawn a line or more '
              'above the tap');
    }
    expect(probes, greaterThan(5), reason: 'the probe never really ran');
  });

  test('measuring flat would really have been wrong', () {
    // the regression this guards: flat measurement puts the breaks in
    // different places. The page COUNT can coincide, so compare the breaks.
    final rich = paginate(
        text: doc.display, style: _style, page: _page, spans: styled);
    final flat = paginate(text: doc.display, style: _style, page: _page);

    List<int> starts(Pagination p) => [
          for (var i = 0; i < p.pageCount; i++)
            p.rangeFor(i, doc.display.length).$1
        ];
    expect(starts(rich), isNot(equals(starts(flat))),
        reason: 'if these agree the styled tree is not reaching the '
            'paginator at all');
  });
}
