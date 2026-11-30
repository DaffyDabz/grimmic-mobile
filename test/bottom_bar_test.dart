/// The settings gear must not sit on top of the buttons.
///
/// The bar centres three pills and pins the gear to the right edge,
/// independently — so on a narrow screen the centred group slides
/// straight underneath it. On an iPhone the gear landed on ＋ Shelf. A
/// 10-inch tablet is wide enough that the two never meet, which is why
/// this survived until the app reached a phone.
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

/// Screens the app actually has to fit on.
const _screens = <String, Size>{
  'iPhone 13 mini': Size(1080, 2340),   // 375pt wide — the tightest
  'iPhone 15': Size(1179, 2556),
  'Galaxy Tab S5e': Size(1600, 2560),
};

Future<void> _pump(WidgetTester tester, Size px, double dpr,
    {double textScale = 1.0}) async {
  tester.view.physicalSize = px;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    home: MediaQuery(
      // `flutter test` lays text out in a fixed-metric stand-in font that
      // is NARROWER than the real one, so at normal size the buttons never
      // grow enough to reach the gear and the overlap cannot be
      // reproduced. Scaling the text up makes them as wide as they are on
      // a real phone — and covers a reader with a large system font, who
      // hits this hardest.
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: ShelfScreen(settings: _settings, library: _lib),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_bar');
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

  for (final entry in _screens.entries) {
    testWidgets('the gear clears the buttons on a ${entry.key}',
        (tester) async {
      await _pump(tester, entry.value, 3.0);

      final gear = tester.getRect(find.byIcon(Icons.settings_outlined));
      for (final label in ['＋ Add Book', 'Quick Read', '＋ Shelf']) {
        final button = tester.getRect(find.text(label));
        expect(button.overlaps(gear), isFalse,
            reason: '$label is under the gear on ${entry.key}');
      }
    });
  }

  // The one that actually discriminates: at normal size in the test font
  // the buttons are too narrow to collide however the bar is built.
  // KNOWN LIMIT, recorded rather than hidden: at 2.0x text on a 375pt
  // phone the bar wraps onto so many lines that the whole screen overflows
  // vertically by ~110px. That is a different defect from the gear overlap
  // — the bar is too TALL, not the gear in the wrong place — and it needs
  // the labels to shrink or the bar to scroll. Not fixed here.
  for (final scale in [1.3, 1.6]) {
    testWidgets('the gear clears the buttons at ${scale}x text',
        (tester) async {
      await _pump(tester, _screens['iPhone 13 mini']!, 3.0, textScale: scale);

      final gear = tester.getRect(find.byIcon(Icons.settings_outlined));
      for (final label in ['＋ Add Book', 'Quick Read', '＋ Shelf']) {
        final button = tester.getRect(find.text(label));
        expect(button.overlaps(gear), isFalse,
            reason: '$label is under the gear at ${scale}x');
      }
    });
  }

  testWidgets('and the buttons are all still on screen', (tester) async {
    await _pump(tester, _screens['iPhone 13 mini']!, 3.0);
    final w = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    for (final label in ['＋ Add Book', 'Quick Read', '＋ Shelf']) {
      final r = tester.getRect(find.text(label));
      expect(r.left, greaterThanOrEqualTo(0.0), reason: '$label runs off left');
      expect(r.right, lessThanOrEqualTo(w), reason: '$label runs off right');
    }
  });
}
