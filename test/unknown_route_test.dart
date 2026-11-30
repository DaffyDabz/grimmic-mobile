/// A book arriving from another app must not kill the app.
///
/// Grimmic reads an incoming book itself, through MainActivity and the
/// grimmic/intake channel. Flutter ALSO takes the intent's URI and offers
/// it up as a named route — and there are no named routes here. With no
/// onUnknownRoute that ends in "Null check operator used on a null value"
/// out of _onUnknownRoute, so tapping a book in Files while Grimmic was
/// already open crashed instead of shelving it: exactly the silent-drop
/// failure the intake path was written to prevent, only louder.
///
/// Seen on a Fire HD 10, 2026-08-13, in the release build.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The shape main.dart builds: a home, no named routes, and a fallback.
  Widget app({bool withFallback = true}) => MaterialApp(
        home: const Scaffold(body: Text('shelf')),
        onUnknownRoute: withFallback
            ? (settings) => MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const Scaffold(body: Text('shelf')),
                )
            : null,
      );

  /// Push [route] and hand back whatever went wrong, from either place it
  /// can surface: thrown straight out, or captured by the harness.
  Future<Object?> push(WidgetTester t, String route) async {
    Object? thrown;
    try {
      t.state<NavigatorState>(find.byType(Navigator)).pushNamed(route);
      await t.pumpAndSettle();
    } catch (e) {
      thrown = e;
    }
    return thrown ?? t.takeException();
  }

  testWidgets('a pushed route from the platform does not crash', (t) async {
    await t.pumpWidget(app());
    // what the engine does with a VIEW intent's URI
    final err = await push(
        t, '/storage/emulated/0/Download/Grimmic/A Book.epub');
    expect(err, isNull, reason: 'pushing a route threw');
    expect(find.text('shelf'), findsOneWidget,
        reason: 'an unknown route should land on the shelf');
  });

  testWidgets('a content:// uri as a route is survivable', (t) async {
    await t.pumpWidget(app());
    final err = await push(
        t, 'content://com.android.providers.downloads/document/42');
    expect(err, isNull);
    expect(find.text('shelf'), findsOneWidget);
  });

  testWidgets('a route with no leading slash is survivable too', (t) async {
    await t.pumpWidget(app());
    expect(await push(t, 'A Book.epub'), isNull);
  });

  testWidgets('WITHOUT the fallback it really does throw', (t) async {
    // proves the guard above is load-bearing rather than decorative
    await t.pumpWidget(app(withFallback: false));
    expect(await push(t, '/some/incoming/book.epub'), isNotNull,
        reason: 'no fallback should be the crash we are fixing');
  });
}
