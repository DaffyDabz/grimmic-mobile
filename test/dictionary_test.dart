/// Word lookup: the same formatting and caching rules as the desktop's
/// Define popup, driven with a fake network so the tests are offline.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/dictionary.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/highlight_text.dart';
import 'package:grimmic/ui/reader_screen.dart';

/// The shape dictionaryapi.dev really returns, trimmed.
String _entry(String word) => jsonEncode([
      {
        'word': word,
        'phonetic': '/ˈɡrɪmɪk/',
        'meanings': [
          {
            'partOfSpeech': 'noun',
            'definitions': [
              {'definition': 'A book of spells.'},
              {'definition': 'A second sense.'},
              {'definition': 'A third, which must not appear.'},
            ],
          },
          {
            'partOfSpeech': 'verb',
            'definitions': [
              {'definition': 'To enchant.'},
            ],
          },
        ],
      }
    ]);

void main() {
  // A widget test drives a fake clock and can never see a real
  // isolate finish, so parse on this one.
  setUpAll(() {
    bookLoader = parseBookInline;
    // measure the book in one go: slicing it schedules a frame per slice,
    // and pumpAndSettle would never settle
    sliceMeasuring = false;
  });

  setUp(() {
    // one test's book must not be measured for another
    forgetMeasuredPages();
  });

  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('grimmic_dict'));
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('formatting', () {
    test('reads like the desktop: phonetic, then tagged senses', () async {
      final d = Dictionary(root, fetcher: (_) async => _entry('grimmic'));
      final text = await d.define('grimmic');
      expect(text.split('\n'), [
        '/ˈɡrɪmɪk/',
        '(noun) A book of spells.',
        '     A second sense.',
        '(verb) To enchant.',
      ]);
    });

    test('a word with no entry says so', () async {
      final d = Dictionary(root, fetcher: (_) async => null);
      expect(await d.define('zzzqqx'), noDefinition);
    });

    test('no network reads as unavailable, not as "no such word"', () async {
      final d = Dictionary(root,
          fetcher: (_) async => throw const SocketException('down'));
      expect(await d.define('grimmic'), offline);
    });
  });

  group('caching', () {
    test('a second lookup does not hit the network', () async {
      var calls = 0;
      final d = Dictionary(root, fetcher: (_) async {
        calls++;
        return _entry('grimmic');
      });
      await d.define('grimmic');
      await d.define('GRIMMIC'); // case folds to the same key
      expect(calls, 1);
    });

    test('the cache is on disk, so it works next launch', () async {
      final first = Dictionary(root, fetcher: (_) async => _entry('oz'));
      final text = await first.define('oz');
      expect(File('${root.path}/dict_cache.json').existsSync(), isTrue);

      final second = Dictionary(root,
          fetcher: (_) async => throw const SocketException('offline'));
      expect(await second.define('oz'), text,
          reason: 'a looked-up word must work offline afterwards');
    });

    test('failures are never cached', () async {
      final d = Dictionary(root, fetcher: (_) async => null);
      await d.define('zzzqqx');
      final raw = File('${root.path}/dict_cache.json');
      if (raw.existsSync()) {
        expect(jsonDecode(raw.readAsStringSync()), isNot(contains('zzzqqx')));
      }
    });

    test('a corrupt cache file is survivable', () async {
      File('${root.path}/dict_cache.json').writeAsStringSync('{not json');
      final d = Dictionary(root, fetcher: (_) async => _entry('oz'));
      expect(await d.define('oz'), contains('A book of spells.'));
    });
  });

  group('contractions', () {
    test("don't falls back to do", () async {
      final asked = <String>[];
      final d = Dictionary(root, fetcher: (url) async {
        asked.add(Uri.parse(url).pathSegments.last);
        return url.endsWith('/do') ? _entry('do') : null;
      });
      final text = await d.define("don't");
      expect(asked, ["don't", 'do']);
      expect(text, contains('A book of spells.'));
    });

    test('the irregulars go to their real stems, not a truncation', () async {
      for (final (word, stem) in [
        ("can't", 'can'),
        ("won't", 'will'),
        ("shan't", 'shall'),
      ]) {
        final asked = <String>[];
        final d = Dictionary(root, fetcher: (url) async {
          asked.add(Uri.parse(url).pathSegments.last);
          return url.endsWith('/$stem') ? _entry(stem) : null;
        });
        expect(await d.define(word), contains('A book of spells.'),
            reason: '$word did not reach $stem');
        expect(asked, [word, stem]);
      }
    });

    test("dog's falls back to dog", () async {
      final asked = <String>[];
      final d = Dictionary(root, fetcher: (url) async {
        asked.add(Uri.parse(url).pathSegments.last);
        return url.endsWith('/dog') ? _entry('dog') : null;
      });
      await d.define("dog's");
      expect(asked, ["dog's", 'dog']);
    });

    test('the fallback does not recurse forever', () async {
      var calls = 0;
      final d = Dictionary(root, fetcher: (_) async {
        calls++;
        return null;
      });
      expect(await d.define("can't"), noDefinition);
      expect(calls, 2, reason: 'retried more than once');
    });
  });

  group('picking the word', () {
    test('a tap inside a word finds the whole word', () {
      const s = 'The Scarecrow blinked.';
      expect(wordAtOffset(s, 6), 'Scarecrow');
      expect(wordAtOffset(s, 4), 'Scarecrow');
      expect(wordAtOffset(s, 12), 'Scarecrow');
    });

    test('apostrophes and hyphens stay inside the word', () {
      expect(wordAtOffset("it can't be", 5), "can't");
      expect(wordAtOffset('a well-worn path', 6), 'well-worn');
    });

    test('a gap belongs to the word before it', () {
      // getPositionForOffset lands past the last character at a word or line
      // end, so the space after a word must still find that word
      expect(wordAtOffset('one two', 3), 'one');
      expect(wordAtOffset('Dorothy went', 7), 'Dorothy');
    });

    test('with no word to either side there is nothing to define', () {
      expect(wordAtOffset('   ', 2), '');
      expect(wordAtOffset('“hi”', 0), '');
      expect(wordAtOffset('one   two', 4), '',
          reason: 'deep in a gap, with no word adjacent either way');
    });

    test('cleanWord refuses what the desktop refuses', () {
      expect(Dictionary.cleanWord('Scarecrow'), 'Scarecrow');
      expect(Dictionary.cleanWord('Emerald City'), 'Emerald City');
      expect(Dictionary.cleanWord('one two three'), '',
          reason: 'more than two words');
      expect(Dictionary.cleanWord('1875'), '');
      expect(Dictionary.cleanWord('a'), '', reason: 'needs two letters');
      expect(Dictionary.cleanWord('“Oz,”'), 'Oz');
    });
  });

  group('in the reader', () {
    testWidgets('long-press offers Define, and it shows the definition',
        (tester) async {
      final library = Library(root);
      await library.load();
      final settings = await Settings.load(root);
      settings.theme = 'ink';
      settings.font = 'Georgia';
      settings.fontSize = 19;
      final book = await library.addBook(File('test/fixtures/book.epub'),
          title: 'Oz');

      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(
          settings: settings,
          library: library,
          book: book,
          dictionary:
              Dictionary(root, fetcher: (_) async => _entry('whatever')),
        ),
      ));
      await tester.pumpAndSettle(const Duration(seconds: 5));

      // walk into the body of the book: the opening pages are a title page
      // and a contents list, where a long-press can land on a blank line
      final size = tester.getSize(find.byType(Scaffold));
      for (var i = 0; i < 5; i++) {
        await tester.tapAt(Offset(size.width * 0.92, size.height * 0.5));
        await tester.pumpAndSettle();
      }
      await tester.longPressAt(Offset(size.width * 0.5, size.height * 0.3));
      await tester.pumpAndSettle();

      expect(find.text('Define'), findsOneWidget);
      expect(find.text('Highlight'), findsOneWidget);

      await tester.tap(find.text('Define'));
      await tester.pumpAndSettle();
      expect(find.textContaining('A book of spells.'), findsOneWidget);
    });
  });
}
