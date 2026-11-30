/// The reader's bar reads the same on both apps: back · contents ·
/// follow ⏮ ▶ ⏭ · Aa · speaker · mode.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/mode_glyph.dart';
import 'package:grimmic/ui/reader_screen.dart';

late Directory _root;
late Library _lib;
late Settings _settings;
late Book _book;

Future<void> _openReader(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
      home: ReaderScreen(settings: _settings, library: _lib, book: _book)));
  await tester.pumpAndSettle();
}

/// Every bar control, left to right, named by what it is.
List<String> _barOrder(WidgetTester tester) {
  final names = <String, IconData>{
    'back': Icons.chevron_left,
    'contents': Icons.menu,
    'follow': Icons.format_align_left,
    'prev': Icons.skip_previous,
    'play': Icons.play_arrow,
    'pause': Icons.pause,
    'next': Icons.skip_next,
    'speaker': Icons.volume_up,
  };
  final found = <double, String>{};
  for (final e in names.entries) {
    for (final el in find.byIcon(e.value).evaluate()) {
      found[tester.getCenter(find.byWidget(el.widget)).dx] = e.key;
    }
  }
  for (final el in find.text('Aa').evaluate()) {
    found[tester.getCenter(find.byWidget(el.widget)).dx] = 'Aa';
  }
  // the mode button is drawn, not a stock icon
  for (final el in find.byType(ModeGlyph).evaluate()) {
    final g = el.widget as ModeGlyph;
    found[tester.getCenter(find.byWidget(el.widget)).dx] =
        g.chest ? 'mode-mimic' : 'mode-grimoire';
  }
  final xs = found.keys.toList()..sort();
  return [for (final x in xs) found[x]!];
}

void main() {
  setUpAll(() {
    bookLoader = parseBookInline;
    sliceMeasuring = false;
  });

  setUp(() async {
    forgetMeasuredPages();
    _root = Directory.systemTemp.createTempSync('grimmic_bar');
    _lib = Library(_root);
    await _lib.load();
    _settings = await Settings.load(_root);
    _settings.theme = 'ink';
    _book = await _lib.addBook(File('test/fixtures/book.epub'),
        title: 'The Wonderful Wizard of Oz', author: 'L. Frank Baum');
  });
  tearDown(() {
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('mimic reads back · contents · follow ⏮ ▶ ⏭ · Aa · speaker · mode',
      (tester) async {
    _settings.readerMode = 'mimic';
    await _openReader(tester);

    expect(_barOrder(tester), [
      'back',
      'contents',
      'follow',
      'prev',
      'play',
      'next',
      'Aa',
      'speaker',
      'mode-mimic',
    ]);
  });

  testWidgets('grimoire keeps the ends and drops the transport',
      (tester) async {
    // There is no reading to follow on a page, and nothing to skip: the
    // desktop swaps the whole transport for the page readout, follow
    // included.
    _settings.readerMode = 'grimoire';
    await _openReader(tester);

    expect(_barOrder(tester), [
      'back',
      'contents',
      'Aa',
      'speaker',
      'mode-grimoire',
    ]);
  });

  testWidgets('the mode button is a chest, drawn rather than borrowed',
      (tester) async {
    // Material has no treasure chest; its nearest icon is a cardboard
    // carton with tape down it, which is what this looked like.
    _settings.readerMode = 'mimic';
    await _openReader(tester);
    expect(find.byIcon(Icons.inventory_2), findsNothing);
    final g = tester.widget<ModeGlyph>(find.byType(ModeGlyph));
    expect(g.chest, isTrue);
  });

  testWidgets('and an open book in Grimoire', (tester) async {
    _settings.readerMode = 'grimoire';
    await _openReader(tester);
    final g = tester.widget<ModeGlyph>(find.byType(ModeGlyph));
    expect(g.chest, isFalse);
  });

  testWidgets('the bookmark button is gone from the bar', (tester) async {
    // Marking a place is a press-and-hold on the sentence you mean, in
    // both apps. The button was a permanent fixture for one gesture.
    await _openReader(tester);
    expect(find.byIcon(Icons.bookmark_border), findsNothing);
    expect(find.byIcon(Icons.bookmark), findsNothing);
  });

  testWidgets('the speaker opens voice and speed', (tester) async {
    _settings.readerMode = 'mimic';
    await _openReader(tester);

    await tester.tap(find.byIcon(Icons.volume_up));
    await tester.pumpAndSettle();

    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Reading voice'), findsOneWidget);
    expect(find.text('Speed'), findsOneWidget);
  });

  testWidgets('Aa still opens the text options', (tester) async {
    await _openReader(tester);
    await tester.tap(find.text('Aa'));
    await tester.pumpAndSettle();
    expect(find.text('Text'), findsOneWidget);
  });

  testWidgets('the way back to the furthest point survives the button',
      (tester) async {
    // It used to live behind a hold on the bookmark button. With that gone
    // it is at the head of the contents sheet's Marks tab.
    _book.furthest = 400;
    _book.position = 0;
    await _openReader(tester);

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Marks ('));
    await tester.pumpAndSettle();

    expect(find.text('Back to where you had read to'), findsOneWidget);
  });
}
