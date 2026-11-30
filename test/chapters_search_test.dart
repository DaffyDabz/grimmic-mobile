/// Chapter list and in-book search, against the real book.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/textproc.dart';
import 'package:grimmic/ui/chapters_sheet.dart';

void main() {
  late Document doc;

  setUpAll(() {
    doc = parseDocument(loadEpub(File('test/fixtures/book.epub')));
  });

  test('finds the chapters', () {
    final chapters = chapterIndexes(doc);
    expect(chapters.length, greaterThan(10),
        reason: 'only ${chapters.length} headings in a 24-chapter book');
    for (final i in chapters) {
      expect(doc.sentences[i].isHeading, isTrue);
    }
    // in reading order
    for (var i = 1; i < chapters.length; i++) {
      expect(chapters[i], greaterThan(chapters[i - 1]));
    }
  });

  test('search finds a word that is really there', () {
    final hits = searchDocument(doc, 'Scarecrow');
    expect(hits.length, greaterThan(20));
    for (final h in hits.take(10)) {
      // the offset really points at the word
      expect(doc.display.substring(h.offset, h.offset + 9).toLowerCase(),
          'scarecrow');
      // and the sentence it names really contains that offset
      final s = doc.sentences[h.sentenceIndex];
      expect(h.offset, greaterThanOrEqualTo(s.start));
    }
  });

  test('search is case-insensitive and ordered', () {
    final lower = searchDocument(doc, 'dorothy');
    final upper = searchDocument(doc, 'DOROTHY');
    expect(lower.length, upper.length);
    for (var i = 1; i < lower.length; i++) {
      expect(lower[i].offset, greaterThan(lower[i - 1].offset));
    }
  });

  test('a word that is not in the book finds nothing', () {
    expect(searchDocument(doc, 'zzzqqxnotaword'), isEmpty);
  });

  test('one-character queries are ignored', () {
    expect(searchDocument(doc, 'a'), isEmpty);
    expect(searchDocument(doc, ' '), isEmpty);
  });

  test('hits carry readable context', () {
    final hits = searchDocument(doc, 'Emerald City');
    expect(hits, isNotEmpty);
    for (final h in hits.take(5)) {
      expect(h.preview.toLowerCase(), contains('emerald city'));
      expect(h.preview.contains('\n'), isFalse,
          reason: 'newlines would break the list layout');
    }
  });

  test('the cap holds on a very common word', () {
    final hits = searchDocument(doc, 'the', cap: 50);
    expect(hits.length, 50);
  });
}
