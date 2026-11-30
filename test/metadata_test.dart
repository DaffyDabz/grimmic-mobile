/// Books should arrive knowing their own name. Checked against the real
/// epub, since there is no rename anywhere in the app — a book filed as
/// "pg55-images" with no author stays that way for ever.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/store.dart';

void main() {
  final epub = File('test/fixtures/book.epub');

  group('reading an epub', () {
    test('it knows its title and author', () {
      final meta = readEpubMeta(epub);
      expect(meta.title, contains('Wizard of Oz'));
      expect(meta.author, isNotEmpty);
      expect(meta.author, isNot(contains(',')),
          reason: 'the name should read the human way round');
      expect(meta.author.toLowerCase(), contains('baum'));
    });

    test('it carries a cover image', () {
      final meta = readEpubMeta(epub);
      expect(meta.cover, isNotNull, reason: 'no cover found in the epub');
      expect(meta.cover!.length, greaterThan(1000));
      // a real image, not a stray xhtml file
      final b = meta.cover!;
      final jpeg = b[0] == 0xFF && b[1] == 0xD8;
      final png = b[0] == 0x89 && b[1] == 0x50;
      expect(jpeg || png, isTrue, reason: 'the cover is not an image');
    });

    test('a file that is not an epub is survivable', () {
      final meta = readEpubMeta(File('test/fixtures/loader_raw.txt'));
      expect(meta.isEmpty, isTrue);
    });

    test('names read the human way round', () {
      expect(flipAuthorName('Baum, L. Frank, 1856-1919'), 'L. Frank Baum');
      expect(flipAuthorName('Carroll, Lewis'), 'Lewis Carroll');
      expect(flipAuthorName('Homer'), 'Homer');
      expect(flipAuthorName(''), '');
      expect(flipAuthorName('Shakespeare, William, 1564-1616'),
          'William Shakespeare');
    });
  });

  group('adding it to the library', () {
    late Directory root;
    late Library lib;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('grimmic_meta');
      lib = Library(root);
      await lib.load();
    });
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a sideloaded book takes its name from the book', () async {
      final book = await lib.addBook(epub);
      expect(book.title, contains('Wizard of Oz'),
          reason: 'it fell back to the filename');
      expect(book.author.toLowerCase(), contains('baum'));
    });

    test('an explicit title still wins', () async {
      final book = await lib.addBook(epub, title: 'My Own Name');
      expect(book.title, 'My Own Name');
    });

    test('the cover is written beside the library and points at a file',
        () async {
      final book = await lib.addBook(epub);
      expect(book.cover, isNotEmpty, reason: 'no cover was saved');
      final file = File(lib.coverPath(book));
      expect(file.existsSync(), isTrue);
      expect(file.lengthSync(), greaterThan(1000));

      // and it survives a reload, which is what the shelf reads
      final again = Library(root);
      await again.load();
      expect(again.byId(book.id)!.cover, book.cover);
      expect(File(again.coverPath(again.byId(book.id)!)).existsSync(), isTrue);
    });

    test('two books added together do not collide', () async {
      final a = await lib.addBook(epub);
      final b = await lib.addBook(epub);
      expect(a.id, isNot(b.id), reason: 'same id, so same file on disk');
      expect(a.file, isNot(b.file));
      expect(a.cover, isNot(b.cover));
      expect(File(lib.bookPath(a)).existsSync(), isTrue);
      expect(File(lib.bookPath(b)).existsSync(), isTrue);
    });

    test('removing then re-adding gives the reader their place back',
        () async {
      final book = await lib.addBook(epub);
      book.position = 412;
      book.furthest = 500;
      book.total = 2146;
      lib.addHighlight(book.id, 10, 40, 'a marked line');
      await lib.save();

      await lib.removeBook(book);
      expect(lib.books, isEmpty);
      expect(lib.highlightsFor(book.id), isEmpty);

      final again = await lib.addBook(epub);
      expect(again.position, 412, reason: 'it started the book over');
      expect(again.furthest, 500);
      expect(lib.highlightsFor(again.id), hasLength(1));
      expect(lib.highlightsFor(again.id).first.preview, 'a marked line');
    });

    test('the stashed place is consumed, not handed out again', () async {
      final book = await lib.addBook(epub);
      book.position = 99;
      await lib.removeBook(book);

      final restored = await lib.addBook(epub);
      expect(restored.position, 99);

      // a SECOND copy of the same file is a new book, not another heir to
      // the same place
      final fresh = await lib.addBook(epub);
      expect(fresh.position, 0, reason: 'the stash was handed out twice');
      expect(lib.removedProgress, isEmpty);
    });
  });
}
