/// Rendering a slice of the book with the reader's own highlights painted
/// under it, and working out which sentence a tap landed on.
library;

import 'package:flutter/material.dart';

import '../core/store.dart';
import '../core/textproc.dart';
import 'theme.dart';

/// Build the spans for [start, end) of [display], tinting any part covered
/// by a highlight. Ranges are clipped to the slice, so a highlight that runs
/// across a page break paints correctly on both pages.
/// A run of the document that should be tinted, and how.
class TintedRange {
  const TintedRange(this.start, this.end, this.background, this.foreground);
  final int start;
  final int end;
  final Color background;
  final Color? foreground;
}

List<InlineSpan> highlightedSpans({
  required String display,
  required int start,
  required int end,
  required List<Highlight> highlights,
  required TextStyle style,
  required GrimmicTheme theme,
  Document? doc,

  /// Search matches and the like, tinted differently from a saved
  /// highlight so the reader can tell what they are looking at. Drawn
  /// through the same cursor as the highlights, so a match inside a mark
  /// still cannot paint a character twice.
  List<TintedRange> extra = const [],
}) {
  final spans = <InlineSpan>[];
  // everything that touches this slice, in order
  final live = <TintedRange>[
    for (final h in highlights)
      if (h.end > start && h.start < end)
        TintedRange(h.start, h.end, theme.userHlBg, theme.userHlFg),
    for (final e in extra)
      if (e.end > start && e.start < end) e,
  ]..sort((a, b) => a.start.compareTo(b.start));

  var cursor = start;
  for (final h in live) {
    final a = h.start.clamp(start, end);
    final b = h.end.clamp(start, end);
    // ranges may overlap each other; never draw a character twice
    if (b <= cursor) continue;
    if (a > cursor) {
      spans.addAll(_styled(display, cursor, a, style, theme, doc));
      cursor = a;
    }
    // Through _styled, exactly like every untinted run. A tint says what
    // colour a stretch of text is, never what SIZE it is — and this used to
    // emit a flat span, so a heading inside a highlight (or inside the
    // read-so-far marker, which covers most of a book in progress) painted
    // at body size and body leading while pagination had measured it at
    // 1.15x with half again the line height.
    //
    // Two things came off that. The heading visibly stopped being a
    // heading once you had read past it; and the painted page no longer
    // laid out like the measured one, which is the single assumption the
    // whole paginator rests on — measure one tree, paint another, and the
    // clamp that trims the page to what fits starts trimming text the
    // break had already counted. That text is not on the next page. It is
    // nowhere.
    spans.addAll(_styled(
      display,
      cursor,
      b,
      style.copyWith(backgroundColor: h.background, color: h.foreground),
      theme,
      doc,
    ));
    cursor = b;
  }
  if (cursor < end) {
    spans.addAll(_styled(display, cursor, end, style, theme, doc));
  }
  return spans;
}

/// Plain text, but headings keep their weight.
///
/// This is the ONE description of how a slice of the book looks. It has to
/// be, because three separate things consume it: pagination measures with
/// it, the page paints with it, and taps are hit-tested against it. When
/// pagination measured a flat style and the page painted 1.15x headings,
/// page breaks fell in the wrong place and every tap below a heading
/// resolved to the wrong character.
List<InlineSpan> styledSpans(String display, int from, int to, TextStyle style,
        GrimmicTheme theme, Document? doc) =>
    _styled(display, from, to, style, theme, doc);

List<InlineSpan> _styled(String display, int from, int to, TextStyle style,
    GrimmicTheme theme, Document? doc) {
  if (doc == null) {
    return [TextSpan(text: display.substring(from, to), style: style)];
  }
  final out = <InlineSpan>[];
  var cursor = from;
  for (final s in doc.sentences) {
    if (s.end <= from) continue;
    if (s.start >= to) break;
    if (!s.isHeading) continue;
    final a = s.start.clamp(from, to);
    final b = s.end.clamp(from, to);
    if (a > cursor) {
      out.add(TextSpan(text: display.substring(cursor, a), style: style));
    }
    if (b > a) {
      out.add(TextSpan(
        text: display.substring(a, b),
        style: style.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.head,
          fontSize: (style.fontSize ?? 16) * 1.15,
          // A heading had nothing but a blank line between it and the text
          // it heads. Extra leading on the heading's own line is the only
          // way to add air without inserting characters that would shift
          // every offset in the document.
          height: (style.height ?? 1.3) * 1.5,
        ),
      ));
    }
    cursor = b > cursor ? b : cursor;
  }
  if (cursor < to) {
    out.add(TextSpan(text: display.substring(cursor, to), style: style));
  }
  return out;
}

/// The word [offset] falls inside, expanded over letters, apostrophes and
/// hyphens. Empty when the finger landed on whitespace or punctuation.
String wordAtOffset(String display, int offset) {
  if (display.isEmpty) return '';
  bool wordy(int i) =>
      i >= 0 && i < display.length && RegExp(r"[A-Za-z'\-]").hasMatch(display[i]);

  var i = offset.clamp(0, display.length - 1);
  // a tap just past the end of a word should still find it
  if (!wordy(i) && wordy(i - 1)) i -= 1;
  if (!wordy(i)) return '';
  var a = i, b = i + 1;
  while (a > 0 && wordy(a - 1)) {
    a--;
  }
  while (b < display.length && wordy(b)) {
    b++;
  }
  return display.substring(a, b);
}

/// Push a dragged range out to whole words.
///
/// A finger cannot land on a letter boundary, and nobody means to quote
/// half of "acquaintance". Leading and trailing space is left outside, so
/// a selection that overshoots into the next line does not carry a run of
/// blanks with it.
(int, int) snapToWords(String display, int from, int to) {
  if (display.isEmpty) return (0, 0);
  bool wordy(int i) =>
      i >= 0 &&
      i < display.length &&
      RegExp(r"[A-Za-z0-9'\-]").hasMatch(display[i]);

  var a = from.clamp(0, display.length);
  var b = to.clamp(0, display.length);
  if (a > b) {
    final t = a;
    a = b;
    b = t;
  }
  // outwards to the start and end of the words the ends fall inside
  while (a > 0 && wordy(a - 1) && wordy(a)) {
    a--;
  }
  while (b < display.length && wordy(b)) {
    b++;
  }
  // then inwards off any whitespace, so the quote does not begin or end
  // with a blank
  while (a < b && display[a].trim().isEmpty) {
    a++;
  }
  while (b > a && display[b - 1].trim().isEmpty) {
    b--;
  }
  return (a, b);
}

/// Character offset in [display] under a tap.
///
/// [span] must be the SAME tree the page was painted from, or the answer
/// drifts further down the page with every heading above the tap.
int offsetAtTap({
  required Offset local,
  required InlineSpan span,
  required int start,
  required double maxWidth,
}) {
  final tp = TextPainter(
    text: span,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: maxWidth);
  return start + tp.getPositionForOffset(local).offset;
}

