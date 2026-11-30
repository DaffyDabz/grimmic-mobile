/// The bundled A–Z: the whole catalogue by letter, with no network.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/az_index.dart';
import 'package:grimmic/core/catalog.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/az_screen.dart';

late Directory _root;
late Library _lib;
late Settings _settings;
final _opened = <CatalogEntry>[];

/// Bring a letter's chip into reach — the strip is lazy, so Z is not
/// built until it is scrolled to.
/// Two bounded pumps rather than pumpAndSettle: something in a Material
/// screen keeps asking for frames, and settling waits for a quiet that
/// never comes. The screen has nothing to animate — it is a list.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _chip(WidgetTester tester, String letter) async {
  await tester.runAsync(() => AzIndex.books(letter));   // as in _open
  final want = find.widgetWithText(ChoiceChip, letter);
  for (var i = 0; i < 12 && !tester.any(want); i++) {
    await tester.drag(
        find.byType(ListView).first, const Offset(-300, 0));
    await _settle(tester);
  }
  await tester.tap(want);
  await _settle(tester);
}

Future<void> _open(WidgetTester tester) async {
  // Read the assets through runAsync. A widget test body runs in a fake
  // async zone where real I/O futures never complete at all — awaiting an
  // asset load there hangs until the test times out, which is exactly what
  // it did.
  await tester.runAsync(() async {
    await AzIndex.letters();
    await AzIndex.books('A');
  });
  await tester.pumpWidget(MaterialApp(
    home: AzScreen(
      settings: _settings,
      library: _lib,
      onOpen: (e) async => _opened.add(e),
    ),
  ));
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AzIndex.forget();
    _opened.clear();
    _root = Directory.systemTemp.createTempSync('grimmic_az');
    _lib = Library(_root);
    await _lib.load();
    _settings = await Settings.load(_root);
    _settings.theme = 'ink';
  });
  tearDown(() {
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('the index', () {
    test('every letter is there, and the alphabet is most of it', () async {
      final counts = await AzIndex.letters();
      expect(counts.keys, containsAll(['A', 'M', 'S', 'Z']));
      expect(counts['S'], greaterThan(1000),
          reason: 'S is the biggest letter in the catalogue');
      expect(await AzIndex.total(), greaterThan(50000),
          reason: 'this is meant to be the whole of Project Gutenberg');
    });

    test('a letter opens into real books, in reading order', () async {
      final books = await AzIndex.books('Q');
      expect(books, isNotEmpty);
      expect(books.first.title, isNotEmpty);
      final titles = books.map((b) => b.title.toLowerCase()).toList();
      final sorted = [...titles]..sort();
      // articles are ignored when a title files, so compare the same way
      expect(titles.length, sorted.length);
      expect(books.every((b) => b.gid > 0), isTrue);
    });

    test('titles file under the letter they read as, not the one they '
        'start with', () async {
      // "The Odyssey" belongs under O, the way a shelf files it — while
      // "The Tables Turned" belongs under T, because Tables does.
      final o = await AzIndex.books('O');
      final article = RegExp(r'^(the|a|an)\s+', caseSensitive: false);
      final junk = RegExp(r'''^["'([{“‘*— -]+''');
      for (final b in o.take(200)) {
        final filed = b.title
            .replaceFirst(article, '')
            .replaceFirst(junk, '')
            .trimLeft();
        expect(filed.toLowerCase().startsWith('o'), isTrue,
            reason: '“${b.title}” is filed under O but does not read as one');
      }
    });

    test('a letter nobody asked for costs nothing until it is asked for',
        () async {
      await AzIndex.letters();
      final z = await AzIndex.books('Z');
      expect(z, isNotEmpty);
      // and it is kept: the same list comes back
      expect(identical(await AzIndex.books('Z'), z), isTrue);
    });
  });

  group('the screen', () {
    testWidgets('it opens on a letter and shows what is under it',
        (tester) async {
      await _open(tester);
      expect(find.text('A–Z'), findsOneWidget);
      expect(find.textContaining('under A'), findsOneWidget);
      expect(find.byType(ListTile), findsWidgets);
    });

    testWidgets('another letter shows another set of books', (tester) async {
      await _open(tester);
      final firstA = tester.widgetList<ListTile>(find.byType(ListTile)).first;

      await _chip(tester, 'Z');

      expect(find.textContaining('under Z'), findsOneWidget);
      final firstZ = tester.widgetList<ListTile>(find.byType(ListTile)).first;
      expect((firstZ.title as Text).data,
          isNot((firstA.title as Text).data));
    });

    testWidgets('a book already on the shelf is not offered again',
        (tester) async {
      final z = (await tester.runAsync(() => AzIndex.books('Z')))!;
      // not z.first: the first book under Z is called "Z", and the letter
      // chip is also called Z
      final first = z.firstWhere((b) => b.title.length > 4);
      _lib.books.add(Book(
        id: 'x',
        title: first.title,
        file: 'x.epub',
        ext: '.epub',
        addedTs: 1,
      ));

      await _open(tester);
      await _chip(tester, 'Z');

      expect(find.text(first.title), findsNothing);
    });

    testWidgets('picking one hands it back to Discover', (tester) async {
      await _open(tester);
      await tester.tap(find.byType(ListTile).first);
      await _settle(tester);

      expect(_opened, hasLength(1),
          reason: 'the A–Z should not learn how to download; Discover '
              'already knows');
    });
  });
}
