/// Taking a book off the shelf and putting it back.
///
/// Progress was stashed against the source PATH. On Android a book added
/// through the picker arrives from a cache directory under a fresh name
/// every time, so the path never matched twice: this feature never once
/// fired for a sideloaded book, and every removal left an entry in
/// library.json that could never be read again.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/store.dart';

void main() {
  late Directory root;
  late Library lib;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('grimmic_resume');
    lib = Library(root);
    await lib.load();
  });
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// A book file of known contents, somewhere that stands in for a cache
  /// directory that changes name each time.
  File dropped(String dir, String name, String body) {
    final d = Directory('${root.path}/incoming/$dir')
      ..createSync(recursive: true);
    return File('${d.path}/$name')..writeAsStringSync(body);
  }

  group('recognising the same book again', () {
    test('name and size match; the path does not have to', () {
      expect(Library.progressKey('/cache/a1b2/book.epub', 500),
          Library.progressKey('/cache/zzzz/book.epub', 500),
          reason: 'the picker hands out a new cache directory every time');
    });

    test('a different book of the same name is not the same book', () {
      expect(Library.progressKey('/x/book.epub', 500),
          isNot(Library.progressKey('/x/book.epub', 900)));
    });

    test('case and slashes do not matter', () {
      expect(Library.progressKey(r'C:\Books\Book.EPUB', 12),
          Library.progressKey('/books/book.epub', 12));
    });

    test('nothing to go on gives no key at all', () {
      expect(Library.progressKey('', 10), isEmpty);
    });
  });

  group('putting it back', () {
    test('progress comes back for a book re-added from another folder',
        () async {
      const body = 'the whole book, twice over, for length';
      final first = dropped('run-one', 'novel.txt', body);
      final book = await lib.addBook(first);
      book.position = 42;
      book.furthest = 57;
      lib.addHighlight(book.id, 3, 9, 'a phrase');
      await lib.save();

      await lib.removeBook(book);
      expect(lib.books, isEmpty);

      // the same file, arriving from a different temporary directory
      final again = dropped('run-two', 'novel.txt', body);
      final back = await lib.addBook(again);

      expect(back.position, 42, reason: 'it started the book over');
      expect(back.furthest, 57);
      expect(lib.highlightsFor(back.id), hasLength(1));
      expect(lib.highlightsFor(back.id).first.preview, 'a phrase');
    });

    test('a book that was never opened leaves nothing behind', () async {
      final f = dropped('a', 'unread.txt', 'never opened');
      final book = await lib.addBook(f);
      await lib.removeBook(book);
      expect(lib.removedProgress, isEmpty,
          reason: 'an entry per removal, for ever, is how library.json '
              'grows without bound');
    });

    test('a genuinely different book does not inherit the progress',
        () async {
      final a = dropped('a', 'novel.txt', 'the first book entirely');
      final book = await lib.addBook(a);
      book.furthest = 30;
      await lib.removeBook(book);

      final b = dropped('b', 'novel.txt', 'a completely different book!!');
      final other = await lib.addBook(b);
      expect(other.furthest, 0,
          reason: 'same name, different bytes — not the same book');
    });

    test('what is remembered is bounded', () async {
      for (var i = 0; i < Library.rememberedRemovals + 12; i++) {
        final f = dropped('n$i', 'book$i.txt', 'body number $i');
        final book = await lib.addBook(f);
        book.furthest = 5; // worth remembering
        await lib.removeBook(book);
      }
      expect(lib.removedProgress.length,
          lessThanOrEqualTo(Library.rememberedRemovals));
    });

    test('it survives being written out and read back', () async {
      const body = 'a book with some length to it';
      final f = dropped('a', 'saved.txt', body);
      final book = await lib.addBook(f);
      book.furthest = 21;
      await lib.removeBook(book);

      final reopened = Library(root);
      await reopened.load();
      final again = dropped('b', 'saved.txt', body);
      final back = await reopened.addBook(again);
      expect(back.furthest, 21);
    });

    test('a book added from bytes resumes too', () async {
      final bytes = Uint8List.fromList('shared over from another app'.codeUnits);
      final book = await lib.addBookBytes(bytes,
          ext: '.txt', title: 'Shared', source: 'shared.txt');
      book.furthest = 8;
      await lib.removeBook(book);

      final back = await lib.addBookBytes(bytes,
          ext: '.txt', title: 'Shared', source: 'shared.txt');
      expect(back.furthest, 8);
    });
  });
}
