/// The branch that decides whether to write over the reader's library.
///
/// It had no test at all, which is a poor state for the code that stands
/// between a temporary problem and losing every book, bookmark and note.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/store.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('grimmic_ro'));
  tearDown(() {
    if (root.existsSync()) {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  File indexOf(Directory d) => File('${d.path}/library.json');

  /// A library with one book in it, written the way the app writes it.
  Future<void> seed() async {
    final lib = Library(root);
    await lib.load();
    final f = File('${root.path}/a.txt')..writeAsStringSync('a book');
    final b = await lib.addBook(f);
    b.furthest = 7;
    await lib.save();
  }

  group('an index that will not parse', () {
    test('is copied aside before anything else happens', () async {
      indexOf(root).writeAsStringSync('{ this is not json');
      final lib = Library(root);
      await lib.load();

      final backups = root
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .toList();
      expect(backups, hasLength(1),
          reason: 'the evidence is the only route back');
      expect(backups.first.readAsStringSync(), '{ this is not json');
    });

    test('having kept a copy, the app may write again', () async {
      indexOf(root).writeAsStringSync('{ this is not json');
      final lib = Library(root);
      await lib.load();
      expect(lib.readOnly, isFalse);

      final f = File('${root.path}/new.txt')..writeAsStringSync('fresh');
      await lib.addBook(f);
      await lib.save();

      final back = Library(root);
      await back.load();
      expect(back.books, hasLength(1));
    });

    test('one bad byte is a parse failure, not a locked file', () async {
      // a truncated or half-synced write: valid-ish JSON with a bad byte
      indexOf(root).writeAsBytesSync([...utf8.encode('{"books": ['), 0xC3]);
      final lib = Library(root);
      await lib.load();

      expect(lib.readOnly, isFalse,
          reason: 'this used to take the locked-file path and leave the app '
              'permanently and silently read-only');
      expect(
          root.listSync().whereType<File>().where(
              (f) => f.path.contains('.corrupt-')),
          isNotEmpty);
    });
  });

  group('an index that parses', () {
    test('is not backed up, and is not lost', () async {
      await seed();
      final before = indexOf(root).readAsStringSync();

      final lib = Library(root);
      await lib.load();
      expect(lib.readOnly, isFalse);
      expect(lib.books, hasLength(1));
      expect(lib.books.first.furthest, 7);
      expect(
          root.listSync().whereType<File>().where(
              (f) => f.path.contains('.corrupt-')),
          isEmpty);
      expect(indexOf(root).readAsStringSync(), before);
    });

    test('an empty library file is simply an empty library', () async {
      indexOf(root).writeAsStringSync('{}');
      final lib = Library(root);
      await lib.load();
      expect(lib.readOnly, isFalse);
      expect(lib.books, isEmpty);
    });

    test('no index at all is a first run, not a failure', () async {
      final lib = Library(root);
      await lib.load();
      expect(lib.readOnly, isFalse);
      expect(lib.books, isEmpty);
    });
  });

  group('read-only means read-only', () {
    test('save writes nothing while it is set', () async {
      await seed();
      final before = indexOf(root).readAsStringSync();

      final lib = Library(root);
      await lib.load();
      lib.readOnly = true;
      final f = File('${root.path}/b.txt')..writeAsStringSync('another');
      await lib.addBook(f);
      await lib.save();

      expect(indexOf(root).readAsStringSync(), before,
          reason: 'writing over an index we could not read turns a lock into '
              'permanent data loss');
    });

    test('one bad book does not take the library down with it', () async {
      indexOf(root).writeAsStringSync(jsonEncode({
        'books': [
          {'id': 'ok', 'title': 'Fine', 'file': 'f.txt', 'ext': '.txt'},
          'this is not a book at all',
          {'id': 'ok2', 'title': 'Also fine', 'file': 'g.txt', 'ext': '.txt'},
        ],
      }));
      final lib = Library(root);
      await lib.load();
      expect(lib.books.map((b) => b.title), ['Fine', 'Also fine']);
      expect(lib.readOnly, isFalse);
    });
  });
}
