/// Pressing More on a Discover row, against a stubbed two-page Gutendex.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/catalog.dart';
import 'package:grimmic/core/catalog_seed.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/discover_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _book(int id) => {
      'id': id,
      'title': 'Book number $id',
      'authors': [
        {'name': 'Writer, A.'}
      ],
      'subjects': const <String>[],
      'bookshelves': const <String>[],
      'formats': {'application/epub+zip': 'https://example/$id.epub'},
    };

/// Page 1 offers a next page; page 2 is the end of the road. Every page
/// carries books nobody has seen before, so anything missing afterwards
/// went missing in the app.
http.Client _twoPages({bool failPageTwo = false}) => MockClient((req) async {
      final page = int.tryParse(req.url.queryParameters['page'] ?? '1') ?? 1;
      if (page > 1 && failPageTwo) {
        return http.Response('upstream is busy', 503);
      }
      final first = page * 1000;
      return http.Response(
        jsonEncode({
          'next': page == 1
              ? 'https://gutendex.com/books/?languages=en&page=2&topic=x'
              : null,
          'results': [for (var i = 0; i < 4; i++) _book(first + i)],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

/// Page 2 stays in flight until [gate] completes, so a test can look at
/// the screen while the fetch is still happening.
http.Client _slowPageTwo(Future<void> gate) => MockClient((req) async {
      final page = int.tryParse(req.url.queryParameters['page'] ?? '1') ?? 1;
      if (page > 1) await gate;
      final first = page * 1000;
      return http.Response(
        jsonEncode({
          'next': page == 1
              ? 'https://gutendex.com/books/?languages=en&page=2&topic=x'
              : null,
          'results': [for (var i = 0; i < 4; i++) _book(first + i)],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

late Directory _root;
late Library _lib;
late Settings _settings;

Future<void> _open(WidgetTester tester, http.Client client) async {
  await tester.pumpWidget(MaterialApp(
    home: DiscoverScreen(
      settings: _settings,
      library: _lib,
      catalog: Catalog(client: client),
    ),
  ));
  await tester.pumpAndSettle();
}

/// The genre's own strip, found through its heading.
Finder _row(String genre) => find
    .descendant(
        of: find.ancestor(of: find.text(genre), matching: find.byType(Column))
            .first,
        matching: find.byType(ListView))
    .first;

/// How many cells the strip holds — every book, plus the More tile.
int _cellsOn(WidgetTester tester, String genre) {
  final view = tester.widget<ListView>(_row(genre));
  return (view.childrenDelegate as SliverChildBuilderDelegate).childCount!;
}

/// Scroll the screen down until a genre's heading is built. The row list
/// is lazy, and the first Scrollable on this screen belongs to the search
/// field, not to it.
Future<void> _revealRow(WidgetTester tester, String genre) async {
  final list = find
      .descendant(
          of: find.byType(RefreshIndicator), matching: find.byType(Scrollable))
      .first;
  for (var i = 0; i < 20 && !tester.any(find.text(genre)); i++) {
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
  }
}

/// Press More the way a reader does: the tile is the last cell, so they
/// have swiped to the end of the row to reach it.
Future<void> _pressMore(WidgetTester tester, String genre) async {
  await tester.scrollUntilVisible(find.text('More'), 600,
      scrollable: find.descendant(of: _row(genre), matching: find.byType(Scrollable))
          .first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('More').first);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_more');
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

  test('no book in the baked-in shelf is stranded without a row', () {
    // The screen draws one row per genreKeywords key, and the seed files
    // its books under the desktop's genre names. Four names had drifted
    // apart — Fantasy, Children & Family, Humor and Poetry — so a hundred
    // and three books sat in the app with nowhere to be shown.
    final homeless =
        seedCatalogue.where((e) => !genreKeywords.containsKey(e.genre)).toList();
    expect(homeless, isEmpty,
        reason: '${homeless.length} books are filed under genres with no row: '
            '${homeless.map((e) => e.genre).toSet()}');
  });

  test('every genre the seed shelf uses is a row', () {
    for (final genre in seedGenres) {
      expect(genreKeywords.keys, contains(genre),
          reason: '$genre has seed books but no row to put them on');
    }
  });

  testWidgets('the rows that were stranded now carry their books',
      (tester) async {
    await _open(tester, _twoPages());
    for (final genre in ['Fantasy', 'Children & Family', 'Humor', 'Poetry']) {
      await _revealRow(tester, genre);
      expect(_cellsOn(tester, genre), greaterThan(1),
          reason: '$genre should be showing the books it was seeded with');
    }
  });

  testWidgets('More adds books to a row instead of replacing them',
      (tester) async {
    // The row was REPLACED with what the catalogue held, and the catalogue
    // holds only what the network sent — so a successful More threw away
    // every book the row was seeded with. Adventure went from eighty tiles
    // to sixty-four while genuinely fetching thirty-two new ones. Since
    // More is the last cell, the reader is standing at the end of the row
    // when they press it, and a shorter row drops them at a new end: it
    // looks exactly like nothing having loaded.
    await _open(tester, _twoPages());
    final before = _cellsOn(tester, 'Adventure');

    await _pressMore(tester, 'Adventure');

    final after = _cellsOn(tester, 'Adventure');
    expect(after, greaterThan(before),
        reason: 'a row must grow when more is fetched, never shrink');
  });

  testWidgets('a More that fails says so instead of doing nothing',
      (tester) async {
    // It returned in silence: no message, no change, the button back to
    // 'More' as though it had never been pressed.
    await _open(tester, _twoPages(failPageTwo: true));
    final before = _cellsOn(tester, 'Adventure');

    await _pressMore(tester, 'Adventure');

    expect(_cellsOn(tester, 'Adventure'), before);
    expect(find.textContaining('Could not fetch more'), findsOneWidget,
        reason: 'a press that achieved nothing must say why');
  });

  testWidgets('the new page goes on the END of the row', (tester) async {
    // The reader had to swipe to the end of the row to reach More, so the
    // new page belongs under their finger. Putting the live results first
    // — right for the opening load, where they should lead — deals the row
    // again and leaves them looking at its middle.
    await _open(tester, _twoPages());
    await _pressMore(tester, 'Adventure');

    // carry on to the very end of the grown row
    await tester.drag(
        find.descendant(of: _row('Adventure'), matching: find.byType(Scrollable))
            .first,
        const Offset(-4000, 0));
    await tester.pumpAndSettle();
    expect(find.text('Book number 2003'), findsWidgets,
        reason: 'the last book fetched should be the last book on the row');
  });

  testWidgets('while it is fetching, the tile shows it is working',
      (tester) async {
    // A cold page from Gutendex takes twenty seconds, and for all of it the
    // tile said '…' — punctuation, sitting still. Nothing about it looked
    // like waiting rather than like nothing having happened.
    final gate = Completer<void>();
    await _open(tester, _slowPageTwo(gate.future));
    await tester.scrollUntilVisible(find.text('More'), 600,
        scrollable: find
            .descendant(of: _row('Adventure'), matching: find.byType(Scrollable))
            .first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('More').first);
    await tester.pump(); // the press registers; the fetch is still out

    expect(find.text('More'), findsNothing,
        reason: 'the label should give way while it works');
    final dots = find.byWidgetPredicate((w) =>
        w is Container && w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).shape == BoxShape.circle);
    expect(dots, findsNWidgets(3));

    // and they move
    final firstFrame = tester.widget<Container>(dots.first).constraints;
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Container>(dots.first).constraints,
        isNot(firstFrame),
        reason: 'a still picture of three dots is no better than "…"');

    gate.complete();
    await tester.pumpAndSettle();
    expect(dots, findsNothing, reason: 'and they stop when the books land');
  });

  testWidgets('a successful More carries the row on to the new books',
      (tester) async {
    // Standing at the end of the row is where More is, so the books that
    // arrive land under the thumb that pressed it: one cover appears where
    // the button was and nothing else on screen moves, which reads as
    // nothing having happened.
    await _open(tester, _twoPages());
    final scrollable = find
        .descendant(of: _row('Adventure'), matching: find.byType(Scrollable))
        .first;
    // swipe to the end, where More lives, and note where that is
    await tester.scrollUntilVisible(find.text('More'), 600,
        scrollable: scrollable);
    await tester.pumpAndSettle();
    final wasAt = tester.widget<Scrollable>(scrollable).controller!.offset;

    await tester.tap(find.text('More').first);
    await tester.pumpAndSettle();

    expect(tester.widget<Scrollable>(scrollable).controller!.offset,
        greaterThan(wasAt),
        reason: 'the row should walk on to what it just fetched');
  });

  testWidgets('and says how many arrived', (tester) async {
    await _open(tester, _twoPages());
    await _pressMore(tester, 'Adventure');
    expect(find.textContaining('4 more in Adventure'), findsOneWidget);
  });

  testWidgets('the row grows by exactly what the second page brought',
      (tester) async {
    // four new books on page 2 of the stub, and not one of the books
    // already on the row given up to make room for them. The More tile
    // goes with them: the stub says page 2 was the last, so there is no
    // more to ask for — hence four books in, one tile out.
    await _open(tester, _twoPages());
    final before = _cellsOn(tester, 'Adventure');
    await _pressMore(tester, 'Adventure');
    expect(_cellsOn(tester, 'Adventure'), before + 4 - 1);
  });
}
