/// Shelf editing: moving books between shelves, ordering them, favouriting,
/// and removing them — the desktop's drag-and-drop, done with a menu.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/shelf_screen.dart';

late Directory _root;
late Library _lib;
late Settings _settings;

Book _add(String title, {double lastRead = 0}) {
  final b = Book(
    id: title,
    title: title,
    file: '$title.txt',
    ext: '.txt',
    addedTs: 1,
    lastReadTs: lastRead,
  );
  _lib.books.add(b);
  return b;
}

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_shelf');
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

  group('the model', () {
    test('moving a book to a shelf puts it there and keeps it there', () {
      final b = _add('One');
      expect(_lib.effectiveShelf(b), 'Want to Read');
      _lib.setBookShelf(b, 'Completed');
      expect(_lib.effectiveShelf(b), 'Completed');
      // opening it must not drag it back to Currently Reading
      b.lastReadTs = 999;
      expect(_lib.effectiveShelf(b), 'Completed');
    });

    test('an unknown shelf falls back to automatic placement', () {
      final b = _add('One', lastRead: 5);
      _lib.setBookShelf(b, 'Nowhere');
      expect(b.shelf, '');
      expect(_lib.effectiveShelf(b), 'Currently Reading');
    });

    test('move up and down reorders, and the order sticks', () {
      final a = _add('A'), b = _add('B'), c = _add('C');
      for (final x in [a, b, c]) {
        _lib.setBookShelf(x, 'Want to Read');
      }
      List<String> order() =>
          _lib.booksOnShelf('Want to Read').map((x) => x.title).toList();
      final start = order();

      final last = _lib.byId(start.last)!;
      expect(_lib.moveOnShelf(last, -1), isTrue);
      final moved = order();
      expect(moved.last, isNot(start.last),
          reason: 'the book did not actually move');
      expect(moved.toSet(), start.toSet(), reason: 'a book went missing');
      expect(moved[1], start.last);
    });

    test('you cannot move off the end of the shelf', () {
      final a = _add('A'), b = _add('B');
      for (final x in [a, b]) {
        _lib.setBookShelf(x, 'Want to Read');
      }
      final first = _lib.booksOnShelf('Want to Read').first;
      expect(_lib.moveOnShelf(first, -1), isFalse);
      final last = _lib.booksOnShelf('Want to Read').last;
      expect(_lib.moveOnShelf(last, 1), isFalse);
    });

    test('an explicit order survives a save and reload', () async {
      final a = _add('A'), b = _add('B'), c = _add('C');
      for (final x in [a, b, c]) {
        _lib.setBookShelf(x, 'Want to Read');
      }
      _lib.moveOnShelf(_lib.booksOnShelf('Want to Read').last, -1);
      final want =
          _lib.booksOnShelf('Want to Read').map((x) => x.title).toList();
      await _lib.save();

      final again = Library(_root);
      await again.load();
      expect(again.booksOnShelf('Want to Read').map((x) => x.title).toList(),
          want);
    });

    test('leaving a shelf renumbers the one left behind', () {
      final a = _add('A'), b = _add('B'), c = _add('C');
      for (final x in [a, b, c]) {
        _lib.setBookShelf(x, 'Want to Read');
      }
      _lib.moveOnShelf(_lib.booksOnShelf('Want to Read').last, -1);
      final middle = _lib.booksOnShelf('Want to Read')[1];
      _lib.setBookShelf(middle, 'Completed');

      final left = _lib.booksOnShelf('Want to Read');
      expect(left.map((x) => x.shelfOrder), [1, 2],
          reason: 'a gap was left in the numbering');
      expect(middle.shelfOrder, 0, reason: 'rank followed it to a new shelf');
    });

    test('a new shelf is added once, however many times it is asked for', () {
      expect(_lib.addShelf('Poetry'), 'Poetry');
      expect(_lib.addShelf(' Poetry '), 'Poetry');
      expect(_lib.shelves.where((s) => s == 'Poetry').length, 1);
      expect(_lib.addShelf('   '), '');
    });

    test('removing a shelf frees its books rather than losing them', () {
      final b = _add('One');
      _lib.addShelf('Poetry');
      _lib.setBookShelf(b, 'Poetry');
      _lib.removeShelf('Poetry');
      expect(_lib.shelves, isNot(contains('Poetry')));
      expect(_lib.books, contains(b));
      expect(_lib.effectiveShelf(b), 'Want to Read');
    });

    test('numbering a shelf is remembered', () async {
      _lib.setRanked('Want to Read', true);
      expect(_lib.isRanked('Want to Read'), isTrue);
      await _lib.save();
      final again = Library(_root);
      await again.load();
      expect(again.isRanked('Want to Read'), isTrue);
      again.setRanked('Want to Read', false);
      expect(again.isRanked('Want to Read'), isFalse);
    });
  });

  group('the screen', () {
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
          MaterialApp(home: ShelfScreen(settings: _settings, library: _lib)));
      await tester.pumpAndSettle();
    }

    /// The shelf list is a lazy ListView, so a shelf below the fold is not
    /// built at all. Discover's host shelf is full height even with no books
    /// on it — as on the desktop — so there is less room above the fold than
    /// there used to be.
    Future<void> reveal(WidgetTester tester, Finder what) async {
      // scrollUntilVisible insists the finder match exactly one widget once
      // it arrives, and a book's name is on both its card and its cover
      for (var i = 0; i < 12 && !tester.any(what); i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('long-press opens the book menu', (tester) async {
      _add('The Wonderful Wizard of Oz');
      await open(tester);

      await tester.longPress(find.text('The Wonderful Wizard of Oz').first);
      await tester.pumpAndSettle();
      expect(find.text('on Want to Read'), findsOneWidget);
      expect(find.text('Move to'), findsOneWidget);
    });

    testWidgets('favouriting from the menu sticks', (tester) async {
      final b = _add('Oz');
      await open(tester);
      await tester.longPress(find.text('Oz').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Favourite'));
      await tester.pumpAndSettle();
      expect(b.favorite, isTrue);
      expect(find.text('Favourited'), findsOneWidget);

      final again = Library(_root);
      await again.load();
      expect(again.byId('Oz')!.favorite, isTrue);
    });

    testWidgets('moving a book to another shelf moves the card',
        (tester) async {
      final b = _add('Oz');
      await open(tester);
      expect(find.text('Want to Read'), findsOneWidget);

      await tester.longPress(find.text('Oz').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Completed'));
      await tester.pumpAndSettle();
      expect(b.shelf, 'Completed');

      // close the sheet and look at the shelf itself
      Navigator.of(tester.element(find.text('Move to'))).pop();
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Completed'));
      expect(find.text('Completed'), findsOneWidget,
          reason: 'the Completed shelf never appeared');
    });

    testWidgets('removing asks first, and Keep really keeps it',
        (tester) async {
      _add('Oz');
      await open(tester);
      await tester.longPress(find.text('Oz').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove this book?'), findsOneWidget);

      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(_lib.books, hasLength(1), reason: 'Keep removed the book');
    });

    testWidgets('a new shelf can be made from the menu', (tester) async {
      final b = _add('Oz');
      await open(tester);
      await tester.longPress(find.text('Oz').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('New shelf…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Poetry');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(_lib.shelves, contains('Poetry'));
      expect(b.shelf, 'Poetry');
    });

    testWidgets('a shelf can be made from the library itself', (tester) async {
      // Making a shelf used to be possible only while moving a BOOK onto
      // it, so an empty shelf could not be made at all — and the route to
      // making any shelf was buried in a book's menu.
      _add('Oz');
      await open(tester);

      await tester.tap(find.text('＋ Shelf'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Poetry');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(_lib.shelves, contains('Poetry'));
      // the shelf list is a lazy ListView, so a shelf below the fold is not
      // built until it is scrolled to
      await tester.scrollUntilVisible(find.text('Poetry'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text('Poetry'), findsWidgets,
          reason: 'the new shelf should be on the shelf list, with no books');
    });

    testWidgets('Discover rides at the end of a shelf, like a book',
        (tester) async {
      // On the desktop there is no Discover button: it is a cover-shaped
      // card at the end of Want to Read, opened the way a book is. The
      // phone had it as a button in the toolbar instead.
      _add('Oz');
      await open(tester);

      expect(find.text('Discover'), findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
      // and not in the bar any more
      expect(find.widgetWithText(OutlinedButton, 'Discover'), findsNothing);
    });

    testWidgets('the tile does not count as a book on its shelf',
        (tester) async {
      // a shelf's header prints how many books are on it, and the tile is
      // not one of them
      _add('Oz', lastRead: 10); // Currently Reading: 1
      await open(tester);

      await reveal(tester, find.text('Want to Read'));
      final row = find
          .ancestor(of: find.text('Want to Read'), matching: find.byType(Row))
          .first;
      final labels = tester
          .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
          .map((t) => t.data)
          .toList();
      expect(labels.last, '0',
          reason: 'Want to Read holds no books, tile or no tile');
    });

    testWidgets('its shelf keeps full height even with no books on it',
        (tester) async {
      // an empty shelf collapses to a single line of hint text, which
      // would have cropped the tile to 26 pixels
      _add('Oz', lastRead: 10); // lands on Currently Reading, not Want to Read
      await open(tester);
      expect(find.text('empty — hold a book to move it here'), findsNothing,
          reason: 'the shelf carrying Discover is not an empty shelf');
      final tile = tester.getSize(find.ancestor(
          of: find.text('Free'), matching: find.byType(Container)).first);
      expect(tile.height, greaterThan(100));
    });

    testWidgets('an empty library can still reach Discover', (tester) async {
      // no books means no shelves are drawn at all, so the one reader with
      // nothing on the shelf would have had no way to find any
      await open(tester);
      expect(find.textContaining('Your shelf is empty'), findsOneWidget);
      expect(find.text('Discover'), findsOneWidget);
    });

    testWidgets('tapping the tile opens Discover', (tester) async {
      _add('Oz');
      await open(tester);
      await tester.tap(find.text('Discover'));
      await tester.pumpAndSettle();
      expect(find.byType(ShelfScreen), findsNothing,
          reason: 'a route was pushed over the library');
    });

    testWidgets('a shelf made from an EMPTY library is drawn on screen',
        (tester) async {
      // The library drew the "your shelf is empty" invitation instead of
      // the shelf list whenever there were no books — which was harmless
      // while a shelf could only be made by moving a book onto one. With
      // ＋ Shelf, the fresh library is exactly where shelves get set up,
      // and the shelf you were just told was added was nowhere on screen.
      await open(tester);
      await tester.tap(find.text('＋ Shelf'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Poetry');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      await reveal(tester, find.text('Poetry'));
      expect(find.text('Poetry'), findsWidgets,
          reason: 'the shelf was made, so it should be somewhere to see');
      expect(find.textContaining('Your shelf is empty'), findsNothing);
    });

    testWidgets('with no books and no shelf of your own, the invitation stays',
        (tester) async {
      await open(tester);
      expect(find.textContaining('Your shelf is empty'), findsOneWidget,
          reason: 'a first-run library should still say what to do');
    });

    testWidgets('a shelf made from the library survives a reload',
        (tester) async {
      await open(tester);
      await tester.tap(find.text('＋ Shelf'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Poetry');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final again = Library(_root);
      await again.load();
      expect(again.shelves, contains('Poetry'));
    });

    testWidgets('asking for a shelf that exists does not make a second',
        (tester) async {
      await open(tester);
      await tester.tap(find.text('＋ Shelf'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Completed');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(_lib.shelves.where((s) => s == 'Completed').length, 1);
    });

    testWidgets('a book can be put back on automatic', (tester) async {
      final b = _add('Oz', lastRead: 10);
      _lib.setBookShelf(b, 'Completed');
      await open(tester);

      await reveal(tester, find.text('Oz'));
      await tester.longPress(find.text('Oz').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Automatic'));
      await tester.pumpAndSettle();

      expect(b.shelf, '');
      expect(_lib.effectiveShelf(b), 'Currently Reading',
          reason: 'an opened book sorts itself into Currently Reading');
    });

    testWidgets('a book can be renamed', (tester) async {
      final b = _add('pg1342-images');
      await open(tester);
      await tester.longPress(find.text('pg1342-images').first);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Pride and Prejudice');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(b.title, 'Pride and Prejudice');
      final again = Library(_root);
      await again.load();
      expect(again.byId('pg1342-images')!.title, 'Pride and Prejudice');
    });

    testWidgets('long-pressing a shelf name opens the shelf menu',
        (tester) async {
      _add('Oz');
      await open(tester);

      await tester.longPress(find.text('Want to Read'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Remove shelf'), findsOneWidget);
      expect(find.textContaining('keeps its books'), findsOneWidget);
    });

    testWidgets('a shelf can be renamed, carrying its books', (tester) async {
      final b = _add('Oz');
      _lib.setBookShelf(b, 'Want to Read');
      await open(tester);

      await tester.longPress(find.text('Want to Read'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Someday');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(_lib.shelves, contains('Someday'));
      expect(_lib.shelves, isNot(contains('Want to Read')));
      expect(b.shelf, 'Someday', reason: 'the book was left behind');
      expect(_lib.booksOnShelf('Someday'), contains(b));
    });

    testWidgets('settings are reachable with an empty library',
        (tester) async {
      await open(tester); // no books at all
      expect(find.textContaining('Your shelf is empty'), findsOneWidget);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Paper'));
      await tester.pumpAndSettle();
      expect(_settings.theme, 'paper');
    });
  });
}
