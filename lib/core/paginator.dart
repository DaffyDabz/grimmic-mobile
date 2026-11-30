/// Split a document into pages.
///
/// The desktop learned this the hard way over eight rounds: if page breaks
/// are computed by walking from wherever you happen to be scrolled, then
/// forward and backward disagree, a part-drawn line hides at the bottom, and
/// the same page reached from two directions looks different.
///
/// So this is a PURE FUNCTION of (text, style, page size). Given the same
/// book and the same typography you get the same pages, every time, whatever
/// order you visit them in. Two rules make that hold:
///
///   1. the usable height is snapped to a whole number of lines, so a page
///      can never end on a half-drawn row;
///   2. a page break lands on a line boundary, found by measuring with the
///      identical TextPainter configuration used to paint.
library;

import 'package:flutter/widgets.dart';

class Pagination {
  const Pagination(this.breaks, this.signature);

  /// Character offset where each page starts; always begins with 0.
  final List<int> breaks;

  /// The layout this was computed for — recompute when it changes.
  final String signature;

  int get pageCount => breaks.length;

  /// Character range shown on [page].
  (int, int) rangeFor(int page, int textLength) {
    if (breaks.isEmpty) return (0, textLength);
    final i = page.clamp(0, breaks.length - 1);
    final start = breaks[i];
    final end = i + 1 < breaks.length ? breaks[i + 1] : textLength;
    return (start, end);
  }

  /// Which page holds [offset].
  int pageOf(int offset) {
    if (breaks.isEmpty) return 0;
    var lo = 0, hi = breaks.length - 1, best = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (breaks[mid] <= offset) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return best;
  }
}

String layoutSignature({
  required int textLength,
  required Size page,
  required TextStyle style,
}) =>
    '$textLength|${page.width.round()}x${page.height.round()}'
    '|${style.fontFamily}|${style.fontSize}|${style.height}';

/// Height of one line in [style] — the unit pages are quantised to.
double lineHeightFor(TextStyle style, double maxWidth) {
  final tp = TextPainter(
    text: TextSpan(text: 'Ag', style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout(maxWidth: maxWidth);
  return tp.height;
}

/// Usable page height, snapped down to a whole number of lines so no page
/// ever shows a sliced row.
double snapHeight(double available, double lineHeight) {
  if (lineHeight <= 0) return available;
  final lines = (available / lineHeight).floor();
  return (lines < 1 ? 1 : lines) * lineHeight;
}

/// Compute every page break in the document.
///
/// Runs one TextPainter layout per page over a bounded slice, so a long book
/// costs a few hundred cheap layouts rather than one enormous one.
/// Builds the span tree for [start, end) exactly as it will be painted.
typedef SliceSpans = InlineSpan Function(int start, int end);

Pagination paginate({
  required String text,
  required TextStyle style,
  required Size page,
  SliceSpans? spans,
}) {
  final run = PaginationRun(
      text: text, style: style, page: page, spans: spans);
  while (!run.done) {
    run.step(budget: null);
  }
  return run.result;
}

/// Pagination done a little at a time.
///
/// Laying out a real book measured at half a second on a desktop and
/// several times that on a tablet, and it happens on the UI thread — on
/// every open, every change of typeface or size, and every rotation. Text
/// layout CANNOT be moved to a background isolate: dart:ui's text engine
/// only exists on the one that owns the window. So it is done in slices
/// small enough to fit inside a frame instead, and the reader keeps a
/// responsive app and a progress line rather than a freeze.
class PaginationRun {
  PaginationRun({
    required this.text,
    required this.style,
    required this.page,
    this.spans,
  }) : signature = layoutSignature(
            textLength: text.length, page: page, style: style) {
    if (text.isEmpty || page.width <= 0 || page.height <= 0) {
      _done = true;
      return;
    }
    final lineHeight = lineHeightFor(style, page.width);
    _usable = snapHeight(page.height, lineHeight);
    _linesPerPage = (_usable / lineHeight).floor().clamp(1, 1 << 20);
    // generous slice: enough characters that a page's worth is certainly
    // inside it, without laying out the whole book at once
    _slice = (_linesPerPage * 120).clamp(400, 40000);
  }

  final String text;
  final TextStyle style;
  final Size page;
  final SliceSpans? spans;
  final String signature;

  final List<int> _breaks = [0];
  var _start = 0;
  var _done = false;
  var _usable = 0.0;
  var _linesPerPage = 1;
  var _slice = 400;

  bool get done => _done;

  /// How far through the book the breaks have got, 0..1.
  double get fraction =>
      text.isEmpty ? 1 : (_start / text.length).clamp(0.0, 1.0);

  /// The breaks found so far. Usable while incomplete: every break in it is
  /// final, because they are computed forward from the start and none of
  /// them can move.
  Pagination get result => Pagination(List.of(_breaks), signature);

  /// Is the page containing [offset] known yet?
  bool reaches(int offset) => _done || (_breaks.isNotEmpty && _start > offset);

  /// Do some work. Stops when [budget] is spent, or runs to the end when it
  /// is null. Returns true once there is nothing left to do.
  bool step({Duration? budget = const Duration(milliseconds: 6)}) {
    if (_done) return true;
    final watch = budget == null ? null : (Stopwatch()..start());
    while (_start < text.length) {
      if (watch != null && watch.elapsed > budget!) return false;
      if (_measureOne()) break;
    }
    _done = true;
    return true;
  }

  /// One page's worth. True when the book has ended.
  bool _measureOne() {
    final start = _start;
    final end = (start + _slice).clamp(0, text.length);
    // Measure what will actually be drawn. Headings are bold and larger, so
    // measuring a flat style put the break in the wrong place and lost a
    // line off the bottom of chapter-opening pages.
    final tp = TextPainter(
      text: spans?.call(start, end) ??
          TextSpan(text: text.substring(start, end), style: style),
      textDirection: TextDirection.ltr,
      maxLines: _linesPerPage,
      ellipsis: null,
    )..layout(maxWidth: page.width);

    // Where does the last line that FITS ENTIRELY actually end?
    //
    // Line heights are not uniform once headings are styled, so a fixed
    // "usable height" cannot say where the last whole line ends — it would
    // cut a heading in half. Walk the real line metrics instead and stop at
    // the last line whose bottom is still inside the page.
    var filled = 0.0;
    for (final line in tp.computeLineMetrics()) {
      if (filled + line.height > page.height) break;
      filled += line.height;
    }
    // a single line taller than the whole page still has to show
    if (filled <= 0) filled = _usable;
    final pos = tp.getPositionForOffset(Offset(page.width, filled - 1));
    var next = start + pos.offset;

    if (next <= start) {
      // a single line longer than the slice, or an unbreakable run: advance
      // by at least one character so this can never spin
      next = (start + 1).clamp(0, text.length);
    }
    if (end >= text.length) {
      // the tail fits on this page — we are done
      if (!tp.didExceedMaxLines) return true;
    }
    if (next >= text.length) return true;
    _breaks.add(next);
    _start = next;
    return false;
  }
}
