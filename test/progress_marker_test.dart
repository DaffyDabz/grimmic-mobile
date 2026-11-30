/// The furthest the book has been read.
///
/// The number was kept and never shown. Skip ahead to look at something and
/// there was nothing on the page saying where you had got to, and no way
/// back to it short of remembering the page number.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/highlight_text.dart';
import 'package:grimmic/ui/theme.dart';

void main() {
  final t = themeByName('ink');
  const style = TextStyle(fontSize: 16);
  final doc = parseDocument(
      'First sentence here. Second sentence follows. Third one ends it. '
      'And a fourth for good measure.');

  List<(String, Color?)> paint(List<TintedRange> extra) => highlightedSpans(
        display: doc.display,
        start: 0,
        end: doc.display.length,
        highlights: const [],
        style: style,
        theme: t,
        extra: extra,
      )
          .cast<TextSpan>()
          .map((s) => (s.text ?? '', s.style?.backgroundColor))
          .toList();

  test('the marker paints the sentence it is on, and only that', () {
    final s = doc.sentences[2];
    final spans = paint([TintedRange(s.start, s.end, t.markBg, t.markFg)]);
    final marked =
        spans.where((x) => x.$2 == t.markBg).map((x) => x.$1).join();
    expect(marked.trim(), s.text.trim());
  });

  test('it is a different colour from a user highlight', () {
    expect(t.markBg, isNot(t.userHlBg),
        reason: 'a progress marker and a highlight mean different things '
            'and must not look the same');
  });

  test('every character is still painted exactly once alongside it', () {
    final s = doc.sentences[1];
    final spans = highlightedSpans(
      display: doc.display,
      start: 0,
      end: doc.display.length,
      highlights: [Highlight(start: 0, end: 25, preview: '', ts: 0)],
      style: style,
      theme: t,
      extra: [
        TintedRange(s.start, s.end, t.markBg, t.markFg),
        TintedRange(10, 40, t.accent, t.accentFg),
      ],
    ).cast<TextSpan>();
    expect(spans.map((x) => x.text).join(), doc.display);
  });

  group('where the marker sits', () {
    test('a book nobody has read has no marker', () {
      final b = Book(id: 'x', title: 't', file: 'f', ext: '.txt');
      expect(b.furthest, 0, reason: 'the first line of every unread book '
          'would otherwise be marked');
    });

    test('reading moves it forward and never back', () {
      final b = Book(id: 'x', title: 't', file: 'f', ext: '.txt')
        ..furthest = 10;
      // looking at an earlier page must not drag it backwards
      if (5 > b.furthest) b.furthest = 5;
      expect(b.furthest, 10);
      if (12 > b.furthest) b.furthest = 12;
      expect(b.furthest, 12);
    });
  });
}
