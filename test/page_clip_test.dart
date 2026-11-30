/// A page must PAINT everything its break gave it.
///
/// The paged view trims the page to the lines that fit, on the reasoning
/// that "a dropped line is not a lost line: it opens the next page". That
/// is only true if the next page STARTS at the dropped line — and it does
/// not. The next page starts at the break the paginator computed. So if
/// the painter can show less than the break allotted, the difference is on
/// no page at all: the reader turns the page and a sentence is gone.
///
/// Every other test in this repo measures in `flutter test`'s fixed-metric
/// stand-in font, where every glyph is the same box and the paginator and
/// the painter therefore agree by construction. page_fit_test.dart says so
/// in its own header. THIS file loads the real Spectral the reader is
/// actually using, at the real geometry of the real tablet, because the
/// disagreement only exists in real metrics.
///
/// Run:  flutter test test/page_clip_test.dart
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/paginator.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/highlight_text.dart';
import 'package:grimmic/ui/theme.dart';

late Document doc;
final _theme = themes['ink']!;

/// The Samsung SM-T720 this was reported on: 1600x2560 at density 360, so
/// a device pixel ratio of 2.25 and a logical screen of 711 x 1138. The
/// reading column caps at maxLineWidth, then the page box takes off the
/// 2px side padding and the 12px top and bottom.
const _boxWidth = maxLineWidth - 4; // 616
const _boxHeight = 967.0;

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final p in paths) {
    final bytes = File(p).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

TextStyle _style(double size, {double spacing = 1.3, String family = 'Spectral'}) =>
    TextStyle(fontFamily: family, fontSize: size, height: spacing);

TextSpan _tree(int a, int b, TextStyle style) => TextSpan(
      children: styledSpans(doc.display, a, b, style, _theme, doc),
      style: style,
    );

/// One past the last character the page can actually paint in [box].
///
/// Mirrors _linesThatFit + the maxLines clamp in reader_screen: lay the
/// page out, keep whole lines while they fit, and see where the last one
/// ends. Returns [b] when the whole range fits.
int _paintedEnd(int a, int b, TextStyle style, Size box) {
  final tp = TextPainter(text: _tree(a, b, style), textDirection: TextDirection.ltr)
    ..layout(maxWidth: box.width);
  var filled = 0.0;
  var lines = 0;
  for (final line in tp.computeLineMetrics()) {
    if (filled + line.height > box.height) break;
    filled += line.height;
    lines++;
  }
  if (lines == 0) return b; // a single line taller than the page still shows
  if (filled >= tp.height - 0.01) return b; // all of it fits
  final pos = tp.getPositionForOffset(Offset(box.width, filled - 1));
  return a + pos.offset;
}

/// Every page of the book at this typography, and what each one loses.
({int pages, int lossy, int chars, String worst}) _sweep(
    TextStyle style, Size box) {
  final pages = paginate(
      text: doc.display,
      style: style,
      page: box,
      spans: (a, b) => _tree(a, b, style));
  var lossy = 0, chars = 0;
  var worst = '';
  var worstLen = 0;
  for (var i = 0; i < pages.pageCount; i++) {
    final (a, b) = pages.rangeFor(i, doc.display.length);
    final painted = _paintedEnd(a, b, style, box);
    if (painted < b) {
      // A line break eats its own trailing space, so one whitespace
      // character falling off the end is the boundary, not a loss. Only
      // text a reader would notice missing counts.
      final dropped = doc.display.substring(painted, b);
      if (dropped.trim().isEmpty) continue;
      lossy++;
      chars += dropped.trim().length;
      if (dropped.trim().length > worstLen) {
        worstLen = dropped.trim().length;
        worst = dropped.replaceAll('\n', ' ').trim();
      }
    }
  }
  return (pages: pages.pageCount, lossy: lossy, chars: chars, worst: worst);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFont('Spectral', [
      'assets/fonts/Spectral-Regular.ttf',
      'assets/fonts/Spectral-Bold.ttf',
    ]);
    doc = parseDocument(loadEpub(File('test/fixtures/book.epub')));
  });

  test('the real font really does have uneven line heights', () {
    // If this fails the rest of the file is meaningless — it would mean the
    // stand-in font is still in use and every page agrees for free.
    const box = Size(_boxWidth, _boxHeight);
    final tp = TextPainter(
        text: _tree(0, 1200, _style(22)), textDirection: TextDirection.ltr)
      ..layout(maxWidth: box.width);
    final heights =
        tp.computeLineMetrics().map((l) => l.height.toStringAsFixed(2)).toSet();
    expect(heights.length, greaterThan(1),
        reason: 'all lines identical -> real font metrics did not load');
  });

  test('size 22 on the tablet: no page paints less than its break', () {
    const box = Size(_boxWidth, _boxHeight);
    final r = _sweep(_style(22), box);
    debugPrint('size 22 -> ${r.pages} pages, ${r.lossy} lossy, '
        '${r.chars} characters unreachable');
    if (r.worst.isNotEmpty) {
      debugPrint('worst loss: "${r.worst.substring(0, r.worst.length.clamp(0, 160))}"');
    }
    expect(r.lossy, 0,
        reason: '${r.lossy} of ${r.pages} pages paint less than the break '
            'gave them; ${r.chars} characters are on no page at all');
  });

  test('and no size from 13 to 34 loses anything', () {
    const box = Size(_boxWidth, _boxHeight);
    final broken = <String>[];
    for (var size = 13.0; size <= 34.0; size += 1) {
      final r = _sweep(_style(size), box);
      if (r.lossy > 0) {
        broken.add('size ${size.toInt()}: ${r.lossy}/${r.pages} pages, '
            '${r.chars} chars');
      }
    }
    expect(broken, isEmpty, reason: broken.join('\n'));
  });

  test('nor any line spacing at the size this was reported at', () {
    final broken = <String>[];
    for (final spacing in [1.0, 1.15, 1.3, 1.45, 1.6, 1.8, 2.0]) {
      final r = _sweep(_style(22, spacing: spacing),
          const Size(_boxWidth, _boxHeight));
      if (r.lossy > 0) {
        broken.add('spacing $spacing: ${r.lossy}/${r.pages} pages, '
            '${r.chars} chars');
      }
    }
    expect(broken, isEmpty, reason: broken.join('\n'));
  });

  test('nor at any plausible height for the tablet body', () {
    // The exact height of the reading area depends on the system bars, and
    // this whole class of bug turns on where the last line falls — so a
    // guess at one height proves nothing. Sweep the band it can be in.
    final broken = <String>[];
    for (var h = 900.0; h <= 1020.0; h += 4) {
      final r = _sweep(_style(22), Size(_boxWidth, h));
      if (r.lossy > 0) {
        broken.add('height ${h.toInt()}: ${r.lossy}/${r.pages} pages, '
            '${r.chars} chars — "${r.worst.substring(0, r.worst.length.clamp(0, 90))}"');
      }
    }
    expect(broken, isEmpty, reason: broken.take(12).join('\n'));
  });

  test('a page painted at the measuring frontier is not overtaken by its break',
      () {
    // While a long book is still being measured, the LAST known break is
    // the frontier, and rangeFor() has no next break to end it with — so it
    // hands the painter everything to the end of the book and the painter
    // clips it to what fits. The reader reads that page and turns. The next
    // page starts at the break the run works out afterwards. If the painter
    // showed less than that break, the difference is on no page.
    //
    // This is the state the reported book was in: every screenshot of it
    // said "still measuring", and the page count was still climbing.
    const box = Size(_boxWidth, _boxHeight);
    final style = _style(22);
    final run = PaginationRun(
        text: doc.display,
        style: style,
        page: box,
        spans: (a, b) => _tree(a, b, style));

    var checked = 0, lossy = 0, chars = 0;
    var worst = '';
    while (!run.done) {
      run.step(budget: const Duration(milliseconds: 2));
      final breaks = run.result.breaks;
      if (breaks.length < 2 || run.done) continue;
      final i = breaks.length - 1; // the provisional, frontier page
      final start = breaks[i];
      // what the reader can actually SEE on it, right now
      final painted = _paintedEnd(start, doc.display.length, style, box);
      // let the run catch up and say where that page really ends
      while (run.result.breaks.length <= i + 1 && !run.done) {
        run.step(budget: const Duration(milliseconds: 2));
      }
      final after = run.result.breaks;
      if (after.length <= i + 1) break;
      final trueEnd = after[i + 1];
      checked++;
      if (painted < trueEnd) {
        final dropped = doc.display.substring(painted, trueEnd).trim();
        if (dropped.isNotEmpty) {
          lossy++;
          chars += dropped.length;
          if (dropped.length > worst.length) worst = dropped;
        }
      }
    }
    debugPrint('frontier pages checked: $checked, lossy: $lossy, '
        'chars unreachable: $chars');
    if (worst.isNotEmpty) {
      debugPrint('worst: "${worst.substring(0, worst.length.clamp(0, 200))}"');
    }
    expect(lossy, 0,
        reason: '$lossy of $checked pages painted at the frontier showed less '
            'than the break that followed them; $chars characters land on no '
            'page. Worst: "${worst.substring(0, worst.length.clamp(0, 120))}"');
  });

  test('nor any of the other three faces', () {
    final broken = <String>[];
    for (final family in ['Crimson', 'PT Serif', 'Cardo', 'Spectral']) {
      final r = _sweep(_style(22, family: family),
          const Size(_boxWidth, _boxHeight));
      if (r.lossy > 0) {
        broken.add('$family: ${r.lossy}/${r.pages} pages, ${r.chars} chars');
      }
    }
    expect(broken, isEmpty, reason: broken.join('\n'));
  });
}
