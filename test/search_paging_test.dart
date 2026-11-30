/// Discover search: it can go deeper than one page, and typing again
/// does not throw away what was fetched.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/catalog.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/discover_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _book(int id, String title) => {
      'id': id,
      'title': title,
      'authors': [
        {'name': 'Writer, A.'}
      ],
      'subjects': const <String>[],
      'bookshelves': const <String>[],
      'formats': {'application/epub+zip': 'https://example/$id.epub'},
    };

/// A search that has two pages; genre rows get nothing, so the only books
/// on screen are the ones the search fetched.
http.Client _searchPages() => MockClient((req) async {
      final q = req.url.queryParameters['search'];
      if (q == null) {
        return http.Response(
            jsonEncode({'next': null, 'results': []}), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      final page = int.tryParse(req.url.queryParameters['page'] ?? '1') ?? 1;
      final first = page * 1000;
      return http.Response(
        jsonEncode({
          'next': page == 1
              ? 'https://gutendex.com/books/?languages=en&page=2&search=$q'
              : null,
          'results': [
            for (var i = 0; i < 4; i++)
              _book(first + i, 'Result $first$i for $q')
          ],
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

Future<void> _search(WidgetTester tester, String q) async {
  await tester.enterText(find.byType(TextField), q);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

/// How many book tiles the results grid is showing.
int _tiles(WidgetTester tester) {
  final grid = tester.widget<GridView>(find.byType(GridView));
  return (grid.childrenDelegate as SliverChildBuilderDelegate).childCount!;
}

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_find');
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

  testWidgets('a search offers to go deeper', (tester) async {
    await _open(tester, _searchPages());
    await _search(tester, 'whale');

    expect(find.text('More'), findsOneWidget,
        reason: 'search stopped dead at one page');
  });

  testWidgets('and going deeper appends instead of replacing',
      (tester) async {
    await _open(tester, _searchPages());
    await _search(tester, 'whale');
    final before = _tiles(tester);

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();

    // four more books, and the More cell goes: page 2 was the last
    expect(_tiles(tester), before + 4 - 1);
    // a title is drawn twice on a tile: on the cover, and under it
    expect(find.text('Result 20000 for whale'), findsWidgets,
        reason: 'the first book of page one should still be there');
  });

  testWidgets('typing again does not throw away what was fetched',
      (tester) async {
    // The typing filter and the network search wrote to the same field, so
    // one keystroke after a search replaced every fetched book with
    // whatever was already on the shelf — usually nothing at all.
    await _open(tester, _searchPages());
    await _search(tester, 'whale');
    final fetched = _tiles(tester);
    expect(fetched, greaterThan(0));

    await tester.enterText(find.byType(TextField), 'whale ');
    await tester.pumpAndSettle();

    expect(find.byType(GridView), findsOneWidget);
    expect(_tiles(tester), fetched,
        reason: 'the fetched results should survive a keystroke');
  });

  testWidgets('the typing filter alone offers no More', (tester) async {
    // it is already showing everything the app holds; there is no deeper
    await _open(tester, _searchPages());
    await tester.enterText(find.byType(TextField), 'ad');
    await tester.pumpAndSettle();

    expect(find.text('More'), findsNothing);
  });

  testWidgets('a search that fails to go deeper says so', (tester) async {
    var page = 0;
    final client = MockClient((req) async {
      if (req.url.queryParameters['search'] == null) {
        return http.Response(jsonEncode({'next': null, 'results': []}), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      page++;
      if (page > 1) return http.Response('busy', 503);
      return http.Response(
        jsonEncode({
          'next': 'https://gutendex.com/books/?languages=en&page=2&search=x',
          'results': [_book(1, 'Only book')],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    await _open(tester, client);
    await _search(tester, 'whale');

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Could not fetch more'), findsOneWidget);
  });
}
