/// Search matches, shown on the page.
///
/// The sheet counted matches and listed them, then threw them away when it
/// closed: the page showed no sign of what you had searched for, so finding
/// the word meant reading the page again looking for it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/highlight_text.dart';
import 'package:grimmic/ui/chapters_sheet.dart';
import 'package:grimmic/ui/theme.dart';

const _text = 'Dorothy lived in Kansas. Kansas was grey. She left Kansas.';

void main() {
  final t = themeByName('ink');
  const style = TextStyle(fontSize: 16);
  final doc = parseDocument(_text);

  /// Every span the page would paint, with its background colour.
  List<(String, Color?)> paint({
    List<Highlight> marks = const [],
    List<TintedRange> extra = const [],
  }) =>
      highlightedSpans(
        display: doc.display,
        start: 0,
        end: doc.display.length,
        highlights: marks,
        style: style,
        theme: t,
        extra: extra,
      )
          .cast<TextSpan>()
          .map((s) => (s.text ?? '', s.style?.backgroundColor))
          .toList();

  group('tinting matches', () {
    test('a match is painted, and the rest of the page is not', () {
      final at = doc.display.indexOf('Kansas');
      final spans = paint(extra: [TintedRange(at, at + 6, t.markBg, t.markFg)]);
      final tinted =
          spans.where((s) => s.$2 == t.markBg).map((s) => s.$1).toList();
      expect(tinted, ['Kansas']);
      expect(spans.where((s) => s.$2 == null), isNotEmpty);
    });

    test('the current match is a different colour from the others', () {
      final all = <int>[];
      var from = 0;
      while (true) {
        final at = doc.display.indexOf('Kansas', from);
        if (at < 0) break;
        all.add(at);
        from = at + 1;
      }
      expect(all.length, 3);

      final spans = paint(extra: [
        for (var i = 0; i < all.length; i++)
          TintedRange(all[i], all[i] + 6, i == 1 ? t.accent : t.markBg,
              i == 1 ? t.accentFg : t.markFg),
      ]);
      expect(spans.where((s) => s.$2 == t.accent).length, 1,
          reason: 'the reader must be able to see which one they are on');
      expect(spans.where((s) => s.$2 == t.markBg).length, 2);
    });

    test('a match inside a saved highlight does not paint twice', () {
      final at = doc.display.indexOf('Kansas');
      final spans = paint(
        marks: [
          Highlight(start: 0, end: 24, preview: '', ts: 0),
        ],
        extra: [TintedRange(at, at + 6, t.markBg, t.markFg)],
      );
      // every character of the document, exactly once, in order
      expect(spans.map((s) => s.$1).join(), doc.display);
    });

    test('every character is painted exactly once, whatever overlaps', () {
      final spans = paint(
        marks: [
          Highlight(start: 5, end: 20, preview: '', ts: 0),
          Highlight(start: 15, end: 30, preview: '', ts: 0),
        ],
        extra: [
          TintedRange(10, 25, t.markBg, t.markFg),
          TintedRange(0, 8, t.accent, t.accentFg),
        ],
      );
      expect(spans.map((s) => s.$1).join(), doc.display,
          reason: 'overlapping ranges used to draw their overlap twice');
    });

    test('a match off this page is not painted on it', () {
      final at = doc.display.indexOf('She');
      final spans = highlightedSpans(
        display: doc.display,
        start: 0,
        end: 20,
        highlights: const [],
        style: style,
        theme: t,
        extra: [TintedRange(at, at + 3, t.markBg, t.markFg)],
      ).cast<TextSpan>();
      expect(spans.map((s) => s.text).join(), doc.display.substring(0, 20));
      expect(spans.where((s) => s.style?.backgroundColor == t.markBg), isEmpty);
    });

    test('a match running across the page edge paints the part on it', () {
      final at = doc.display.indexOf('Kansas');
      final spans = highlightedSpans(
        display: doc.display,
        start: 0,
        end: at + 3, // cut through the middle of the word
        highlights: const [],
        style: style,
        theme: t,
        extra: [TintedRange(at, at + 6, t.markBg, t.markFg)],
      ).cast<TextSpan>();
      final tinted = spans
          .where((s) => s.style?.backgroundColor == t.markBg)
          .map((s) => s.text)
          .join();
      expect(tinted, 'Kan');
    });
  });

  group('finding the matches', () {
    test('every occurrence is found, in order', () {
      final hits = searchDocument(doc, 'Kansas');
      expect(hits.length, 3);
      expect(hits.map((h) => h.offset).toList(),
          [for (final h in hits) h.offset]..sort());
    });

    test('case does not matter', () {
      expect(searchDocument(doc, 'kansas').length, 3);
      expect(searchDocument(doc, 'KANSAS').length, 3);
    });

    test('one letter is not a search', () {
      expect(searchDocument(doc, 'K'), isEmpty);
    });
  });
}
