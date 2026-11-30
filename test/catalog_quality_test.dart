/// The catalogue's own quality rules, and the encodings a text file can
/// really arrive in.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/catalog.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _book(
  int id,
  String title, {
  String author = 'Someone, A.',
  List<String> subjects = const ['Fiction'],
  List<String> languages = const ['en'],
  bool epub = true,
}) =>
    {
      'id': id,
      'title': title,
      'authors': [
        {'name': author}
      ],
      'subjects': subjects,
      'bookshelves': const [],
      'languages': languages,
      'formats': epub
          ? {'application/epub+zip': 'https://example/$id.epub'}
          : {'text/html': 'https://example/$id.html'},
    };

Catalog _catalogOf(List<Map<String, dynamic>> results) => Catalog(
    client: MockClient((_) async => http.Response(
        jsonEncode({'next': null, 'results': results}), 200,
        headers: {'content-type': 'application/json; charset=utf-8'})));

void main() {
  group('what the catalogue refuses', () {
    test('books in another language', () async {
      final c = _catalogOf([
        _book(1, 'Keep Me'),
        _book(2, 'Gardez-moi', languages: ['fr']),
      ]);
      final r = await c.search('x');
      expect(r.map((e) => e.gid), [1]);
    });

    test('erotica, which broad topic rows otherwise surface', () async {
      final c = _catalogOf([
        _book(1, 'Keep Me'),
        _book(2, 'Not This', subjects: ['Erotic stories', 'Fiction']),
        _book(3, 'Nor This', subjects: ['Pornography']),
      ]);
      final r = await c.search('x');
      expect(r.map((e) => e.gid), [1]);
    });

    test('a title too long to be a book', () async {
      final c = _catalogOf([
        _book(1, 'Keep Me'),
        _book(2, 'The Complete Works ${'and More ' * 20}'),
      ]);
      final r = await c.search('x');
      expect(r.map((e) => e.gid), [1]);
    });

    test('titles are cleaned of Gutenberg markers', () async {
      final c =
          _catalogOf([_book(1, 'A Tale\nof Two Cities\$bA Story of Paris')]);
      final r = await c.search('x');
      expect(r.single.title, 'A Tale of Two Cities A Story of Paris');
      expect(r.single.title, isNot(contains('\n')));
      expect(r.single.title, isNot(contains(r'$b')));
    });
  });

  group('dedup key', () {
    test('two editions of the same book collapse', () {
      expect(Catalog.dedupKey('The Wonderful Wizard of Oz'),
          Catalog.dedupKey('Wonderful Wizard of Oz, The!'));
    });

    test('different books do not', () {
      expect(Catalog.dedupKey('Moby Dick'),
          isNot(Catalog.dedupKey('Robinson Crusoe')));
    });

    test('leading articles and punctuation are ignored', () {
      expect(Catalog.dedupKey('A Christmas Carol'),
          Catalog.dedupKey('Christmas Carol'));
    });
  });

  group('text file encodings', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('grimmic_enc'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    File write(String name, List<int> bytes) {
      final f = File('${dir.path}/$name');
      f.writeAsBytesSync(bytes);
      return f;
    }

    test('plain utf-8 reads back unchanged', () {
      const text = 'Dorothy said, “Come here” — quickly…';
      expect(loadTxt(write('a.txt', utf8.encode(text))), text);
    });

    test('a utf-8 BOM is stripped, not read as a character', () {
      const text = 'Chapter One';
      final f = write('b.txt', [0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
      final got = loadTxt(f);
      expect(got, text);
      expect(got.codeUnitAt(0), 'C'.codeUnitAt(0),
          reason: 'the BOM survived into the text');
    });

    test('Windows punctuation survives instead of becoming controls', () {
      // cp1252: 0x93/0x94 curly quotes, 0x97 em dash, 0x85 ellipsis
      final bytes = [
        ...'She said, '.codeUnits,
        0x93,
        ...'Come here'.codeUnits,
        0x94,
        0x20,
        0x97,
        0x20,
        ...'and paused'.codeUnits,
        0x85,
      ];
      final got = loadTxt(write('c.txt', bytes));
      expect(got, 'She said, “Come here” — and paused…');
      // the failure this replaces: C1 control characters reaching the voice
      for (final r in got.runes) {
        expect(r < 0x80 || r > 0x9F, isTrue,
            reason: 'a C1 control character survived: $r');
      }
    });

    test('a latin-1 accented byte still decodes', () {
      final got = loadTxt(write('d.txt', [...'caf'.codeUnits, 0xE9]));
      expect(got, 'café');
    });
  });

  group('adding the same file twice', () {
    late Directory root;
    late Library lib;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('grimmic_dup');
      lib = Library(root);
      await lib.load();
    });
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('the second copy is recognised', () async {
      final src = File('test/fixtures/book.epub');
      expect(lib.alreadyHave(src), isFalse);
      await lib.addBook(src);
      expect(lib.alreadyHave(src), isTrue,
          reason: 'two cards, each with their own progress');
    });

    test('a different book is not', () async {
      await lib.addBook(File('test/fixtures/book.epub'));
      final other = File('${root.path}/other.txt');
      other.writeAsStringSync('a completely different book entirely');
      expect(lib.alreadyHave(other), isFalse);
    });
  });
}
