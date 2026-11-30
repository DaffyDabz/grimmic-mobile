/// Colours the reader pins, over the theme they chose.
///
/// The four themes are all-or-nothing, so wanting a different highlight
/// meant changing the whole page. Overrides sit on top: anything not
/// deliberately pinned still follows the theme.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/ui/theme.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('grimmic_colors');
  });
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('with nothing pinned, the theme is untouched', () async {
    final s = await Settings.load(root);
    s.theme = 'ink';
    expect(themeFor(s).userHlBg, themes['ink']!.userHlBg);
    expect(themeFor(s).fg, themes['ink']!.fg);
    expect(themeFor(s).markBg, themes['ink']!.markBg);
  });

  test('a pinned highlight replaces only the highlight', () async {
    final s = await Settings.load(root);
    s.theme = 'ink';
    s.colorHighlight = 0xFFA5D6A7;
    final t = themeFor(s);
    expect(t.userHlBg, const Color(0xFFA5D6A7));
    // everything else still comes from the theme
    expect(t.hlBg, themes['ink']!.hlBg);
    expect(t.markBg, themes['ink']!.markBg);
    expect(t.fg, themes['ink']!.fg);
  });

  test('the ink on a pinned colour stays readable', () async {
    final s = await Settings.load(root);
    for (final c in readingSwatches) {
      s.colorHighlight = c;
      final t = themeFor(s);
      final bg = t.userHlBg.computeLuminance();
      final fg = t.userHlFg.computeLuminance();
      // light background -> dark ink, and the other way round
      expect((bg - fg).abs(), greaterThan(0.3),
          reason: 'swatch ${c.toRadixString(16)} left unreadable text on it');
    }
  });

  test('unpinned colours still follow a theme change', () async {
    final s = await Settings.load(root);
    s.colorHighlight = 0xFF90CAF9; // pinned
    s.theme = 'ink';
    final ink = themeFor(s);
    s.theme = 'paper';
    final paper = themeFor(s);
    expect(paper.userHlBg, ink.userHlBg, reason: 'the pinned one holds');
    expect(paper.fg, isNot(ink.fg), reason: 'the rest still moves');
    expect(paper.markBg, isNot(ink.markBg));
  });

  test('a pinned colour can be given back to the theme', () async {
    final s = await Settings.load(root);
    s.theme = 'nord';
    s.colorText = 0xFF15130F;
    expect(themeFor(s).fg, const Color(0xFF15130F));
    s.colorText = null;
    expect(themeFor(s).fg, themes['nord']!.fg);
  });

  test('choices survive a save and reload', () async {
    final s = await Settings.load(root);
    s.colorText = 0xFFE8E2D5;
    s.colorSpoken = 0xFFFFD54F;
    s.colorMark = 0xFF80CBC4;
    s.colorHighlight = 0xFFCE93D8;
    await s.save();

    final again = await Settings.load(root);
    expect(again.colorText, 0xFFE8E2D5);
    expect(again.colorSpoken, 0xFFFFD54F);
    expect(again.colorMark, 0xFF80CBC4);
    expect(again.colorHighlight, 0xFFCE93D8);
    expect(themeFor(again).hlBg, const Color(0xFFFFD54F));
  });

  test('a settings file written before colours existed still loads',
      () async {
    File('${root.path}\\settings.json')
        .writeAsStringSync('{"theme":"ink","grimoire_size":22}');
    final s = await Settings.load(root);
    expect(s.colorText, isNull);
    expect(s.colorHighlight, isNull);
    expect(themeFor(s).fg, themes['ink']!.fg);
    expect(s.fontSize, 22);
  });
}
