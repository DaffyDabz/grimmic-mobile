/// A saved place should survive the book changing shape underneath it.
///
/// A position is an INDEX. Trimming the publisher's matter shortened every
/// Gutenberg book, so every index saved before that pointed at the wrong
/// line. The words are what actually identify the place.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';

const before = '''
Publisher preamble one. Publisher preamble two.

Publisher preamble three.

## Chapter I.

The first real sentence. The second real sentence.

The third real sentence, which is where the reader stopped.

The fourth real sentence.
''';

// the same book with the preamble trimmed away — every index shifts
const after = '''
## Chapter I.

The first real sentence. The second real sentence.

The third real sentence, which is where the reader stopped.

The fourth real sentence.
''';

void main() {
  late Directory root;
  late Library lib;
  late Document docBefore;
  late Document docAfter;
  late int stop;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('grimmic_anchor');
    lib = Library(root);
    await lib.load();
    docBefore = parseDocument(before);
    docAfter = parseDocument(after);
    stop = docBefore.sentences.indexWhere((s) => docBefore.display
        .substring(s.start, s.end)
        .contains('where the reader stopped'));
    expect(stop, greaterThan(0));
  });
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  Book saved() => Book(
        id: 't1', title: 'T', file: 't.txt', ext: '.txt',
        position: stop, furthest: stop,
        anchor: Library.anchorFor(docBefore, stop),
      );

  test('an anchor is the words, not the number', () {
    final b = saved();
    expect(b.anchor, isNotEmpty);
    expect(b.anchor, contains('where the reader stopped'));
  });

  test('the place follows the words when the book is re-shaped', () {
    final b = saved();
    expect(lib.reanchor(b, docAfter), isTrue, reason: 'nothing moved');
    expect(b.position, isNot(stop), reason: 'the index did not change');
    final landed =
        docAfter.display.substring(docAfter.sentences[b.position].start,
            docAfter.sentences[b.position].end);
    expect(landed, contains('where the reader stopped'));
  });

  test('an ordinary open moves nothing', () {
    final b = saved();
    lib.reanchor(b, docAfter);
    expect(lib.reanchor(b, docAfter), isFalse);
  });

  test('a book with no anchor is left alone', () {
    final b = Book(id: 't2', title: 'T', file: 't.txt', ext: '.txt',
        position: 3);
    expect(lib.reanchor(b, docAfter), isFalse);
    expect(b.position, 3);
  });

  test('words that are gone entirely leave the place where it was', () {
    final b = Book(id: 't3', title: 'T', file: 't.txt', ext: '.txt',
        position: 2, anchor: 'A sentence that appears nowhere at all');
    expect(lib.reanchor(b, docAfter), isFalse);
    expect(b.position, 2);
  });

  test('the anchor survives a save and load', () async {
    final b = saved();
    lib.books.add(b);
    await lib.save();
    final again = Library(root);
    await again.load();
    expect(again.books.single.anchor, b.anchor);
  });
}
