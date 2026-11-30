/// The Top 100 row: the most downloaded hundred, in the API's own order,
/// without taking those books out of the genre rows they belong to.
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

Map<String, dynamic> _book(int id, String title, {String subject = ''}) => {
      'id': id,
      'title': title,
      'authors': [
        {'name': 'Writer, A.'}
      ],
      'subjects': [if (subject.isNotEmpty) subject],
      'bookshelves': const <String>[],
      'formats': {'application/epub+zip': 'https://example/$id.epub'},
    };

/// Popular pages of 32, four of them; genre rows get their own books, and
/// one book — gid 500 — is on BOTH, which is the interesting case.
http.Client _popular() => MockClient((req) async {
      final isTop = req.url.queryParameters['sort'] == 'popular';
      final page = int.tryParse(req.url.queryParameters['page'] ?? '1') ?? 1;
      if (isTop) {
        final first = (page - 1) * 32;
        return http.Response(
          jsonEncode({
            'next': page < 4
                ? 'https://gutendex.com/books/?languages=en&sort=popular'
                    '&page=${page + 1}'
                : null,
            'results': [
              for (var i = 0; i < 32; i++)
                if (first + i == 0)
                  _book(500, 'A book in two places', subject: 'Adventure')
                else
                  _book(9000 + first + i, 'Popular ${first + i}'),
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      // a genre row, holding the shared book too
      return http.Response(
        jsonEncode({
          'next': null,
          'results': [
            _book(500, 'A book in two places', subject: 'Adventure'),
            _book(501, 'Only in a genre row', subject: 'Adventure'),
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

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_top');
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

  test('it is a hundred books, in the order the API gave them', () async {
    final c = Catalog(client: _popular());
    final top = await c.top100();

    expect(top, hasLength(100));
    expect(top.first.title, 'A book in two places',
        reason: 'the ranking is the API\'s own; nothing here re-sorts it');
    expect(top.map((e) => e.gid).toSet(), hasLength(100),
        reason: 'no book should appear twice in its own row');
  });

  test('a part-fetched hundred is not remembered as the hundred', () async {
    var calls = 0;
    final c = Catalog(client: MockClient((req) async {
      calls++;
      if (calls > 2) return http.Response('busy', 503);
      return http.Response(
        jsonEncode({
          'next': 'https://gutendex.com/books/?languages=en&sort=popular&page=2',
          'results': [for (var i = 0; i < 32; i++) _book(i + 1, 'Book $i')],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }));

    final first = await c.top100();
    expect(first.length, lessThan(100));
    // asking again must go back to the network rather than serve the stub
    final before = calls;
    await c.top100();
    expect(calls, greaterThan(before));
  });

  testWidgets('the row is drawn, and leads', (tester) async {
    await _open(tester, _popular());
    expect(find.text('Top 100'), findsOneWidget);
  });

  testWidgets('a book in the hundred still appears in its genre row',
      (tester) async {
    // Every other row claims its books so nothing is drawn twice on the
    // page. The hundred is a cross-section of the others, so if it claimed
    // as well it would strip Adventure of its most famous titles.
    await _open(tester, _popular());

    expect(find.text('A book in two places'), findsNWidgets(4),
        reason: 'it should be in the hundred AND in Adventure — and a '
            'title is drawn twice per tile, on the cover and under it');
  });

  testWidgets('the row carries no More button — a hundred is a hundred',
      (tester) async {
    await _open(tester, _popular());
    final row = find
        .descendant(
            of: find
                .ancestor(of: find.text('Top 100'), matching: find.byType(Column))
                .first,
            matching: find.byType(ListView))
        .first;
    final view = tester.widget<ListView>(row);
    final cells =
        (view.childrenDelegate as SliverChildBuilderDelegate).childCount!;
    expect(cells, 100);
  });
}
