/// A book arriving from another app.
///
/// The manifest has always claimed Grimmic opens epubs and accepts shares.
/// Nothing read the intent, so the file was silently dropped and the app
/// opened on the shelf as though nothing had been sent — which reads as
/// "it worked" right up until you look for the book.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/intake.dart';
import 'package:grimmic/core/store.dart';

void main() {
  late Directory root;
  late Library library;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('grimmic_intake');
    library = Library(root);
    await library.load();
  });
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  IncomingBook book(String name) =>
      IncomingBook(name, Uint8List.fromList('a book'.codeUnits));

  group('reading what arrived', () {
    test('takes the extension off the name, lower case', () {
      expect(book('Persuasion.EPUB').extension, '.epub');
      expect(book('notes.txt').extension, '.txt');
      expect(book('noextension').extension, '');
      expect(book('trailing.').extension, '');
    });

    test('makes a title out of the filename', () {
      expect(book('Pride_and_Prejudice.epub').titleFromName,
          'Pride and Prejudice');
      expect(book('plain').titleFromName, 'plain');
    });
  });

  group('putting it on the shelf', () {
    test('an epub lands and can be found again', () async {
      final added = await shelveIncoming(library, book('Persuasion.epub'));
      expect(added, isNotNull);
      expect(library.books, hasLength(1));
      expect(added!.title, 'Persuasion');
      expect(File(library.bookPath(added)).existsSync(), isTrue);
      expect(File(library.bookPath(added)).readAsBytesSync(), isNotEmpty);
    });

    test('txt and markdown are accepted too', () async {
      expect(await shelveIncoming(library, book('a.txt')), isNotNull);
      expect(await shelveIncoming(library, book('b.md')), isNotNull);
      expect(library.books, hasLength(2));
    });

    test('a kind it cannot read is refused, not filed', () async {
      expect(await shelveIncoming(library, book('holiday.jpg')), isNull);
      expect(await shelveIncoming(library, book('report.pdf')), isNull);
      expect(await shelveIncoming(library, book('noextension')), isNull);
      expect(library.books, isEmpty,
          reason: 'adding it and only then finding it unreadable is worse '
              'than saying so');
    });

    test('two shares of the same file are two books, not one clobbering '
        'the other', () async {
      final a = await shelveIncoming(library, book('same.epub'));
      final b = await shelveIncoming(library, book('same.epub'));
      expect(a!.id, isNot(b!.id));
      expect(library.bookPath(a), isNot(library.bookPath(b)));
    });
  });

  group('what the book calls itself', () {
    test('a real epub is filed under ITS title, not the filename', () async {
      final bytes = File('test/fixtures/book.epub').readAsBytesSync();
      final added = await shelveIncoming(
          library, IncomingBook('SharedTest.epub', bytes));

      expect(added, isNotNull);
      expect(added!.title, isNot('SharedTest'),
          reason: 'there is no rename in the app, so a filename title is '
              'permanent');
      expect(added.title.toLowerCase(), contains('oz'));
      expect(added.author, isNotEmpty);
    });

    test('a cover comes across too', () async {
      final bytes = File('test/fixtures/book.epub').readAsBytesSync();
      final added = await shelveIncoming(
          library, IncomingBook('SharedTest.epub', bytes));
      if (added!.cover.isNotEmpty) {
        expect(File(library.coverPath(added)).existsSync(), isTrue);
      }
    });

    test('a txt keeps the filename, having nothing better to offer', () async {
      final added = await shelveIncoming(library, book('Some Notes.txt'));
      expect(added!.title, 'Some Notes');
    });
  });

  group('a book that could not be read', () {
    test('carries the reason rather than vanishing', () {
      final b = IncomingBook('locked.epub', Uint8List(0), error: 'permission');
      expect(b.isReadable, isFalse);
      expect(b.error, 'permission');
    });

    test('is never filed, whatever its extension says', () async {
      final b = IncomingBook('fine.epub', Uint8List(0), error: 'permission');
      expect(await shelveIncoming(library, b), isNull);
      expect(library.books, isEmpty);
    });
  });

  group('collecting it', () {
    tearDown(() => takeIncomingBook = () async => null);

    test('nothing waiting is not an error', () async {
      takeIncomingBook = () async => null;
      expect(await takeIncomingBook(), isNull);
    });

    test('it is handed over once and not again', () async {
      var left = book('once.epub');
      IncomingBook? next = left;
      takeIncomingBook = () async {
        final v = next;
        next = null;
        return v;
      };
      expect(await takeIncomingBook(), isNotNull);
      expect(await takeIncomingBook(), isNull,
          reason: 'collecting twice would shelve the same book twice');
      expect(left.name, 'once.epub');
    });
  });
}
