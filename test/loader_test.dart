/// The Dart epub loader against the desktop's, on a real book.
///
/// Note one deliberate difference: the desktop walks the OPF *manifest*,
/// this walks the *spine*. Spine is the reading order and is what every
/// reader uses; manifest order merely happens to match on most books. If it
/// ever diverges the desktop is the one that is wrong, so the assertions
/// below compare content, not blind equality.
library;
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/textproc.dart';

void main() {
  final epub = File('test/fixtures/book.epub');
  final wantRaw = File('test/fixtures/loader_raw.txt').readAsStringSync();
  final summary = jsonDecode(
      File('test/fixtures/loader.json').readAsStringSync())
      as Map<String, dynamic>;

  test('reads the whole book', () {
    final raw = loadEpub(epub, trim: false);
    expect(raw.length, greaterThan(150000),
        reason: 'far less text than the desktop found');
    // within a few percent of the desktop's extraction
    final ratio = raw.length / (summary['raw_len'] as int);
    expect(ratio, closeTo(1.0, 0.02),
        reason: 'extracted ${raw.length} chars vs desktop '
            '${summary['raw_len']}');
  });

  test('starts and ends on the same text as the desktop', () {
    final raw = loadEpub(epub, trim: false);
    final head = (summary['raw_head'] as String).trim();
    final tail = (summary['raw_tail'] as String).trim();
    expect(raw.trimLeft().startsWith(head.substring(0, 60)), isTrue,
        reason: 'begins with:\n${raw.substring(0, 120)}');
    expect(raw.contains(tail.substring(tail.length - 60)), isTrue,
        reason: 'the desktop\'s final text is missing');
  });

  test('is byte-identical to the desktop extraction', () {
    // the strong form: if this passes, spine and manifest agreed for this
    // book and every downstream offset matches too
    expect(loadEpub(epub, trim: false), wantRaw);
  });

  test('trims the publisher matter exactly as the desktop does', () {
    // This one guards the SHARED library. Both apps write sentence indices
    // into the same library.json, so if one trimmed a character more than
    // the other, every saved position and highlight would land in the wrong
    // place on the other device.
    final want =
        File('test/fixtures/loader_trimmed.txt').readAsStringSync();
    expect(loadEpub(epub, trim: true), want);
  });

  test('the trim takes the boilerplate and nothing else', () {
    final raw = loadEpub(epub, trim: false);
    final cut = loadEpub(epub, trim: true);
    expect(cut.length, lessThan(raw.length), reason: 'nothing was cut');
    for (final phrase in ['Release date', 'Most recently updated',
                          'full refund', 'Literary Archive Foundation']) {
      expect(raw.contains(phrase), isTrue,
          reason: 'fixture no longer contains $phrase to remove');
      expect(cut.contains(phrase), isFalse, reason: '$phrase survived');
    }
    // and the story is intact
    expect(cut.contains('Dorothy'), isTrue);
    expect(cut.length, greaterThan(raw.length * 0.95));
  });

  group('an illustrated book', () {
    final ill = File('test/fixtures/illustrated.epub');

    test('the plate credit and captions never reach the reader', () {
      final raw = loadEpub(ill, trim: false);
      final cut = loadEpub(ill, trim: true);

      // the fixture has to contain the problem for the test to mean anything
      expect(raw.contains('Copyright 1894'), isTrue);
      expect(raw.contains('He came down to see the place'), isTrue);

      expect(cut.contains('Copyright 1894'), isFalse,
          reason: 'the plate credit is still being read aloud');
      // The caption STAYS. It was printed in the edition, and removing it
      // threw away real text — a Boethius volume captions its frontispiece
      // with the transcription of the inscription on the diptych.
      expect(cut.contains('He came down to see the place'), isTrue,
          reason: 'the caption is the book’s own words');
      expect(cut.contains('A stray caption'), isTrue);
    });

    test("the publisher's notices go, the book does not", () {
      final keep = loadEpub(ill, trim: true, dropPublisher: false);
      final cut = loadEpub(ill, trim: true, dropPublisher: true);
      expect(keep.contains('All rights reserved'), isTrue,
          reason: 'fixture lost its notices');
      expect(cut.contains('Copyright, 1918'), isFalse);
      expect(cut.contains('All rights reserved'), isFalse);
      expect(cut.contains('Printed in the United States'), isFalse);
      // documented trade-off: a bare imprint carries no legal phrase, and
      // every rule that caught one also caught prose
      expect(cut.contains('DODD, MEAD AND COMPANY 1920'), isTrue);
      expect(cut.contains('It is a truth universally acknowledged.'), isTrue);
    });

    test('a notice deep in the book is out of reach', () {
      final deep = '## Chapter I.\n\n${'Prose. ' * 2000}'
          '\n\nAll rights reserved';
      expect(stripPublisherMatter(deep), deep);
    });

    test('a long block is prose whatever it says', () {
      final long = 'Copyright is a theme of this chapter. ${'Prose. ' * 120}';
      expect(stripPublisherMatter(long), long);
    });

    test('a printed page number is not read out mid-sentence', () {
      final raw = loadEpub(ill, trim: false);
      final cut = loadEpub(ill, trim: true);
      expect(raw.contains('296'), isTrue, reason: 'fixture lost its marker');
      expect(cut.contains('296'), isFalse,
          reason: 'the page number is still in the prose');
      // and the sentence it sat inside is whole
      expect(cut.contains('Doctor, I don’t expect you to touch it'), isTrue);
      expect(cut.contains('A page marker that shows nothing.'), isTrue);
    });

    test("the transcriber's credit never opens the book", () {
      final cut = loadEpub(ill, trim: true);
      expect(cut.contains('Produced by Anne'), isFalse);
      // the half that ran past a paragraph break, mid-name-list
      expect(cut.contains('Online Distributed Proofreading'), isFalse);
      // it no longer OPENS on a credit — the first line is the imprint,
      // which is kept deliberately (see the publisher test below)
      expect(cut.trimLeft().startsWith('Produced by'), isFalse,
          reason: 'opens on ${cut.substring(0, 60)}');
      expect(cut.contains('## Chapter I.'), isTrue);
    });

    test("'produced by' as ordinary English survives", () {
      // Moby-Dick, Pride and Prejudice, Sherlock and Two Cities all use the
      // phrase in prose; a rule that matched it anywhere would cut a
      // sentence out of the middle of each
      final cut = loadEpub(ill, trim: true);
      expect(cut.contains('produced by the entrance of servants'), isTrue);
    });

    test('and the prose is untouched', () {
      final cut = loadEpub(ill, trim: true);
      expect(cut.contains('It is a truth universally acknowledged.'), isTrue);
      expect(cut.contains('This was invitation enough.'), isTrue);
      expect(cut.contains('The last line of the story.'), isTrue);
      expect(cut.contains('## Chapter I.'), isTrue);
      expect(cut.contains('Release date'), isFalse);
      expect(cut.contains('full refund'), isFalse);
    });

    test('exactly as the desktop trims it', () {
      // both apps write sentence indices into the same library.json
      final want =
          File('test/fixtures/illustrated_trimmed.txt').readAsStringSync();
      expect(loadEpub(ill, trim: true), want);
    });
  });

  test('parses to the same sentences as the desktop', () {
    final doc = parseDocument(loadEpub(epub, trim: false));
    expect(doc.sentences.length, summary['sentences'],
        reason: 'sentence count differs');
    expect(doc.display.length, summary['display_len'],
        reason: 'display length differs');

    final firsts = (summary['first_sentences'] as List).cast<String>();
    for (var i = 0; i < firsts.length; i++) {
      expect(doc.sentences[i].text, firsts[i], reason: 'sentence $i');
    }
    final lasts = (summary['last_sentences'] as List).cast<String>();
    for (var i = 0; i < lasts.length; i++) {
      expect(doc.sentences[doc.sentences.length - lasts.length + i].text,
          lasts[i],
          reason: 'tail sentence $i');
    }
  });

  test('every sentence span addresses its own text', () {
    final doc = parseDocument(loadEpub(epub));
    for (final s in doc.sentences) {
      expect(doc.display.substring(s.start, s.end), s.text);
    }
  });
}
