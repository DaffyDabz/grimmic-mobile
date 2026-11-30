/// Two things the desktop could do that the phone could not: read a
/// passage that is not a book yet, and open straight into the book you
/// were reading instead of the Library.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/intake.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/reader_screen.dart';
import 'package:grimmic/ui/shelf_screen.dart';

late Directory _root;
late Library _lib;
late Settings _settings;

Widget _wrap(Widget child) => MaterialApp(home: child);

/// Is every surrogate in [s] half of a real pair? A lone one is the bug.
bool _paired(String s) {
  final units = s.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 >= units.length ||
          units[i + 1] < 0xDC00 ||
          units[i + 1] > 0xDFFF) {
        return false;
      }
      i++;
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      return false; // a trailing half with no lead before it
    }
  }
  return true;
}

/// Leave the reader the way the back gesture does, and settle on the shelf.
Future<void> _backToShelf(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(_wrap(ShelfScreen(settings: _settings, library: _lib)));
  await tester.pumpAndSettle();
}

void main() {
  // A widget test drives a fake clock and can never see a real isolate
  // finish, so parse on this one.
  setUpAll(() {
    bookLoader = parseBookInline;
    sliceMeasuring = false;
  });

  setUp(() async {
    // nothing was shared into the app; the real one asks the host platform,
    // which a widget test has no answer from
    takeIncomingBook = () async => null;
    forgetMeasuredPages();
    _root = Directory.systemTemp.createTempSync('grimmic_quick');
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

  group('Quick Read', () {
    testWidgets('a pasted passage becomes a book and opens', (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField),
          'A note to myself\nThe rest of the passage follows here.');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      expect(_lib.books.length, 1, reason: 'the passage should be filed');
      expect(_lib.books.first.title, 'A note to myself',
          reason: 'the first line names it, the way a title page would');
      expect(find.byType(ReaderScreen), findsOneWidget,
          reason: 'quick means it opens, not that it waits on a shelf');
    });

    testWidgets('the filed passage is really the text that was pasted',
        (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kept\nWord for word.');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      final b = _lib.books.first;
      final file = File('${_root.path}/library/${b.file}');
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'Kept\nWord for word.');
    });

    testWidgets('closing the reader clears it away entirely', (tester) async {
      // The desktop never writes a quick read down at all: close it and
      // there is nothing left. This one has to be a Book for the reader to
      // open it, so closing the reader is where it stops being one.
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Gone when I am done');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      expect(_lib.books, hasLength(1), reason: 'it exists while being read');
      final file = File('${_root.path}/library/${_lib.books.single.file}');

      await _backToShelf(tester);
      expect(_lib.books, isEmpty, reason: 'and not a moment longer');
      expect(file.existsSync(), isFalse, reason: 'the text goes with it');

      final again = Library(_root);
      await again.load();
      expect(again.books, isEmpty, reason: 'nothing was written down');
    });

    testWidgets('it never lands on Completed', (tester) async {
      // A pasted passage is short, and a short book crosses 95% the moment
      // it opens — which filed it under Completed, beside real books
      // somebody had actually read.
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField), 'One sentence. And a second one.');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      final book = _lib.books.single;
      book.furthest = book.total;
      expect(_lib.maybeAutocomplete(book), isFalse);
      expect(_lib.effectiveShelf(book), isNot('Completed'));
    });

    testWidgets('one left behind by a crash is swept at the next launch',
        (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'The app died here');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      // the app is killed with the reader open: nobody clears it

      final next = Library(_root);
      await next.load();
      expect(next.books, hasLength(1), reason: 'it is on disk for now');
      expect(await next.sweepQuickReads(), 1);
      expect(next.books, isEmpty);
    });

    testWidgets('it is never the book resume-on-launch opens', (tester) async {
      // currentBook() is whatever was read last, and a quick read is the
      // most recent thing in the library for as long as it lasts
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Not my book');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      expect(_lib.currentBook(), isNull);
    });

    testWidgets('a very long first line is cut down to a title',
        (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x' * 200);
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      expect(_lib.books.first.title.length, lessThanOrEqualTo(61),
          reason: 'a 200-character title would swallow the shelf card');
    });

    testWidgets('cancelling files nothing', (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Never mind');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(_lib.books, isEmpty);
      expect(find.byType(ReaderScreen), findsNothing);
    });

    testWidgets('an empty paste files nothing', (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      expect(_lib.books, isEmpty);
    });

    testWidgets('it is reachable from an empty library', (tester) async {
      // the one library that most needs it: nothing on the shelf yet
      await _open(tester);
      expect(find.text('Quick Read'), findsOneWidget);
    });

    testWidgets('every bar button can actually be hit on a phone',
        (tester) async {
      // find.text matches a widget that has been laid out OFF the screen,
      // so findsOneWidget says nothing about whether a finger can reach it.
      // The suite's default surface is 800x600 — a landscape tablet — where
      // all four buttons fit on one line, so nothing about a phone was ever
      // tested.
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _open(tester);
      for (final label in ['\uFF0B Add Book', 'Quick Read', '\uFF0B Shelf']) {
        expect(find.text(label).hitTestable(), findsOneWidget,
            reason: '"$label" should be on the screen, not past its edge');
      }

      // the bar itself is a band across the foot of the screen, not an
      // island the width of its buttons
      final bar = tester.getSize(find.ancestor(
          of: find.text('Quick Read'), matching: find.byType(Container)).first);
      expect(bar.width, 360);

      await tester.tap(find.text('Quick Read').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('the passage box survives the keyboard on a short screen',
        (tester) async {
      // The field takes focus by itself, so the keyboard is up the whole
      // time the prompt exists, and a dialog gives back whatever height the
      // keyboard takes. Left to share out what remains, the field shrank
      // under one line: you paste, and cannot see a word of what went in.
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _open(tester);
      await tester.tap(find.text('Quick Read').hitTestable());
      await tester.pumpAndSettle();

      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      final box = tester.getSize(find.byType(TextField));
      expect(box.height, greaterThan(56),
          reason: 'a passage box under one line is a box you cannot read');
    });
  });

  group('Quick Read identity', () {
    testWidgets('a second passage starts clean, however long the first was',
        (tester) async {
      // A removed book is remembered under basename(source)|byteLength so
      // it can resume if it comes back. Quick reads used to share the
      // constant source 'quick read', so two unrelated passages of the
      // same byte length were the same book to the library, and the second
      // opened partway in wearing the first one's progress.
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField), 'One. Two. Three. Four. Five!!');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      final first = _lib.books.single;
      first.position = 3;
      first.furthest = 4;
      final bytes = File('${_root.path}/library/${first.file}').lengthSync();
      await _backToShelf(tester);

      const other = 'Milk. Eggs. Bread. Jam. Tea!!';
      expect(utf8.encode(other).length, bytes,
          reason: 'the test only means anything if the lengths match');

      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), other);
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      final second = _lib.books.single;
      expect(second.position, 0,
          reason: 'a passage nobody has read opens at its first line');
      expect(second.furthest, 0);
      expect(_lib.bookmarks[second.id] ?? [], isEmpty);
    });

    testWidgets('clearing one leaves nothing behind to inherit',
        (tester) async {
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Read a little of this');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      _lib.books.single.position = 2;
      _lib.books.single.furthest = 3;
      await _backToShelf(tester);

      expect(_lib.removedProgress, isEmpty,
          reason: 'a quick read is cleared away, not filed for its return');
    });

    testWidgets('a title is cut between characters, never through one',
        (tester) async {
      // substring(0, 60) counts UTF-16 code units, so a cut can land inside
      // an emoji and leave half of one in the title — which the phone
      // writes into library.json happily and the desktop's writer cannot
      // save at all.
      await _open(tester);
      await tester.tap(find.text('Quick Read'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField), '${'a' * 59}\u{1F600} and the rest');
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();

      final title = _lib.books.single.title;
      expect(_paired(title), isTrue,
          reason: 'half an emoji in "$title" cannot be written as UTF-8');
      expect(utf8.encode(title).isNotEmpty, isTrue);
    });
  });

  group('Resume on launch', () {
    Book shelve(String title, {double lastRead = 0}) {
      final b = Book(
        id: title,
        title: title,
        file: '$title.txt',
        ext: '.txt',
        addedTs: 1,
        lastReadTs: lastRead,
      );
      Directory('${_root.path}/library').createSync(recursive: true);
      File('${_root.path}/library/${b.file}')
          .writeAsStringSync('A short book. It has two sentences.');
      _lib.books.add(b);
      return b;
    }

    testWidgets('off by default, so launching lands on the Library',
        (tester) async {
      shelve('Oz', lastRead: 10);
      await _open(tester);
      expect(find.byType(ReaderScreen), findsNothing);
      expect(find.text('Library'), findsOneWidget);
    });

    testWidgets('on, it opens the last book read', (tester) async {
      shelve('Older', lastRead: 5);
      shelve('Newest', lastRead: 50);
      _settings.resumeOnLaunch = true;

      await _open(tester);
      expect(find.byType(ReaderScreen), findsOneWidget);
      final reader =
          tester.widget<ReaderScreen>(find.byType(ReaderScreen));
      expect(reader.book.title, 'Newest',
          reason: 'the last book read, not merely the last book added');
    });

    testWidgets('on, with nothing read yet, it stays on the Library',
        (tester) async {
      shelve('Unopened');
      _settings.resumeOnLaunch = true;
      await _open(tester);
      expect(find.byType(ReaderScreen), findsNothing);
    });

    test('the setting is written under the desktop’s own key', () async {
      _settings.resumeOnLaunch = true;
      await _settings.flush();
      final again = await Settings.load(_root);
      expect(again.resumeOnLaunch, isTrue);
      expect(File('${_root.path}/settings.json').readAsStringSync(),
          contains('"resume_on_launch":true'),
          reason: 'the desktop reads this key out of the same file');
    });
  });
}
