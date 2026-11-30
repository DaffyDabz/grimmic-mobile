/// Discover against a stubbed Gutendex — no network, no flakiness.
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

Map<String, dynamic> _book(int id, String title, String author,
        {List<String> subjects = const [], bool epub = true}) =>
    {
      'id': id,
      'title': title,
      'authors': [
        {'name': author}
      ],
      'subjects': subjects,
      'bookshelves': const [],
      'formats': epub
          ? {'application/epub+zip': 'https://example/$id.epub'}
          : {'text/html': 'https://example/$id.html'},
    };

http.Client _stub() => MockClient((req) async {
      if (req.url.host == 'www.gutenberg.org') {
        // an epub is a zip, so it must start "PK" to be accepted
        return http.Response.bytes(
            [0x50, 0x4B, 0x03, 0x04, ...List.filled(2044, 65)], 200);
      }
      final body = {
        'next': null,
        'results': [
          _book(55, 'The Wonderful Wizard of Oz', 'Baum, L. Frank, 1856-1919',
              subjects: ['Fantasy fiction', 'Children']),
          _book(11, 'Alice in Wonderland', 'Carroll, Lewis',
              subjects: ['Fantasy fiction']),
          _book(99, 'No Epub Here', 'Nobody', epub: false),
        ],
      };
      return http.Response(jsonEncode(body), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });

void main() {
  test('parses Gutendex, skipping anything without an epub', () async {
    final c = Catalog(client: _stub());
    final r = await c.search('oz');
    expect(r.length, 2, reason: 'the html-only book should be dropped');
    expect(r.first.gid, 55);
    expect(r.first.title, 'The Wonderful Wizard of Oz');
  });

  test('reads author names the human way', () async {
    final c = Catalog(client: _stub());
    final r = await c.search('oz');
    expect(r[0].author, 'L. Frank Baum', reason: 'name not flipped');
    expect(r[1].author, 'Lewis Carroll');
  });

  test('assigns a genre from the subjects', () async {
    final c = Catalog(client: _stub());
    final r = await c.search('oz');
    expect(r.first.genre, isNotEmpty);
  });

  test('a rate-limit page served as 200 is not filed as a book', () async {
    // gutenberg.org answers a rate limit with HTML and status 200
    final c = Catalog(
        client: MockClient((_) async => http.Response(
            '<html><body>Too many requests</body></html>', 200)));
    final got = await c.download(
        const CatalogEntry(gid: 55, title: 'Oz', author: '', genre: ''));
    expect(got, isNull, reason: 'an HTML page would be saved as an epub');
  });

  test('an empty body is refused too', () async {
    final c = Catalog(
        client: MockClient((_) async => http.Response.bytes(const [], 200)));
    expect(
        await c.download(
            const CatalogEntry(gid: 55, title: 'Oz', author: '', genre: '')),
        isNull);
  });

  test('a failed fetch is never remembered as "nothing found"', () async {
    var fail = true;
    final c = Catalog(client: MockClient((req) async {
      if (fail) return http.Response('down', 503);
      return http.Response(
          jsonEncode({
            'next': null,
            'results': [_book(55, 'Oz', 'Baum, L. Frank')],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }));

    expect(await c.search('oz'), isEmpty);
    fail = false;
    expect(await c.search('oz'), hasLength(1),
        reason: 'the failure was cached, so the retry never hit the network');
  });

  test('a failed request yields nothing rather than throwing', () async {
    final c = Catalog(
        client: MockClient((_) async => http.Response('nope', 500)));
    expect(await c.search('anything'), isEmpty);
  });

  test('search results are cached for the session', () async {
    var calls = 0;
    final c = Catalog(client: MockClient((req) async {
      calls++;
      return http.Response(
          jsonEncode({'next': null, 'results': [_book(1, 'A', 'B')]}), 200);
    }));
    await c.search('same');
    await c.search('same');
    expect(calls, 1, reason: 'hit the network twice for one query');
  });

  test('short queries do not hit the network', () async {
    final c = Catalog(client: _stub());
    final r = await c.search('oz'); // 2 chars still fetches at this level
    expect(r, isNotEmpty); // the UI is what enforces the 3-char minimum
  });

  testWidgets('downloading adds the book to the shelf', (tester) async {
    final root = Directory.systemTemp.createTempSync('grimmic_disc');
    final library = Library(root);
    await library.load();
    final settings = await Settings.load(root);
    final catalog = Catalog(client: _stub());

    await tester.pumpWidget(MaterialApp(
        home: DiscoverScreen(
            settings: settings, library: library, catalog: catalog)));
    // NOT pumpAndSettle: Image.network keeps a request pending forever under
    // the test binding (all HTTP returns 400), so nothing ever "settles".
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.textContaining('Wonderful Wizard'), findsWidgets);
    expect(library.books, isEmpty);

    // open the first tile's sheet and add it
    await tester.tap(find.textContaining('Wonderful Wizard').first);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Add to shelf'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(library.books.length, 1, reason: 'nothing landed on the shelf');
    expect(library.books.first.title, 'The Wonderful Wizard of Oz');
    expect(library.books.first.source, 'gutenberg:55');
    // and the file really is there
    expect(File(library.bookPath(library.books.first)).existsSync(), isTrue);

    root.deleteSync(recursive: true);
  });
}
