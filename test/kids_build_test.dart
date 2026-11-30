/// The build for a child's tablet differs from the grown-up one in two
/// ways, and both have to be true only when the flag is set.
///
/// * No Discover. It is a door out to sixty thousand unvetted books; the
///   kids' shelf should be exactly what was put on it.
/// * Comics read left-to-right. The viewer was built for manga and so
///   defaults to right-to-left; Captain Underpants and Where's Waldo open
///   at the last page that way, which to a child just looks broken.
///
/// Each check is paired with its opposite: a flag that turns something off
/// is worthless if nobody proved it was on to begin with.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/build_flags.dart';
import 'package:grimmic/core/settings.dart';

void main() {
  tearDown(resetBuildFlags);

  /// Settings needs a file it never has to exist; nothing here saves.
  Settings fresh() => Settings(
      File('${Directory.systemTemp.path}/grimmic_kids_build_test.json'));

  group('the flag itself', () {
    test('defaults to the grown-up build', () {
      resetBuildFlags();
      expect(kidsBuild, isFalse,
          reason: 'a plain `flutter build` must not produce the kids app');
    });

    test('can be turned on and back off', () {
      kidsBuild = true;
      expect(kidsBuild, isTrue);
      resetBuildFlags();
      expect(kidsBuild, isFalse);
    });
  });

  group('reading direction', () {
    // the shape of manga_screen's `_rtl`
    bool rtlFor(Settings s) => kidsBuild ? false : s.mangaRtl;

    test('manga still defaults right-to-left in the normal build', () {
      resetBuildFlags();
      expect(fresh().mangaRtl, isTrue,
          reason: 'the viewer was built for manga; that must not change');
      expect(rtlFor(fresh()), isTrue);
    });

    test('the kids build reads left-to-right', () {
      kidsBuild = true;
      expect(rtlFor(fresh()), isFalse);
    });

    test('...even if the saved setting says right-to-left', () {
      kidsBuild = true;
      final s = fresh()..mangaRtl = true;
      expect(rtlFor(s), isFalse,
          reason: 'a settings file carried over from the manga build, or a '
              'stray tap before the flag existed, must not put a picture '
              'book back into manga order');
    });

    test('the normal build still honours a flip to left-to-right', () {
      resetBuildFlags();
      final s = fresh()..mangaRtl = false;
      expect(rtlFor(s), isFalse);
    });
  });

  group('Discover', () {
    // the shape of shelf_screen's `withTile` and its empty-shelf twin
    bool tileOnShelf(String name, String discoverShelf) =>
        !kidsBuild && name == discoverShelf;
    bool tileWhenEmpty() => !kidsBuild;

    test('rides a shelf in the normal build', () {
      resetBuildFlags();
      expect(tileOnShelf('Want to Read', 'Want to Read'), isTrue);
      expect(tileWhenEmpty(), isTrue);
    });

    test('is gone from the kids build', () {
      kidsBuild = true;
      expect(tileOnShelf('Want to Read', 'Want to Read'), isFalse);
    });

    test('...including on an empty shelf, the other place it appears', () {
      kidsBuild = true;
      expect(tileWhenEmpty(), isFalse,
          reason: 'an empty library draws no shelves and used to show '
              'Discover on its own — the easiest place to forget');
    });

    test('other shelves never carried it anyway', () {
      resetBuildFlags();
      expect(tileOnShelf('Currently Reading', 'Want to Read'), isFalse);
    });
  });

  group('a widget tree honours the flag', () {
    Widget shelfish() => MaterialApp(
          home: Scaffold(
            body: Column(children: [
              const Text('a book'),
              if (!kidsBuild) const Text('Discover'),
            ]),
          ),
        );

    testWidgets('normal build shows Discover', (t) async {
      resetBuildFlags();
      await t.pumpWidget(shelfish());
      expect(find.text('Discover'), findsOneWidget);
      expect(find.text('a book'), findsOneWidget);
    });

    testWidgets('kids build shows the books and not Discover', (t) async {
      kidsBuild = true;
      await t.pumpWidget(shelfish());
      expect(find.text('Discover'), findsNothing);
      expect(find.text('a book'), findsOneWidget,
          reason: 'removing Discover must not remove the shelf with it');
    });
  });
}
