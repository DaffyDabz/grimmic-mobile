/// How long does laying out a whole book actually take?
///
/// Pagination happens on the UI thread inside LayoutBuilder, on every open,
/// every font change and every rotation. Text layout CANNOT be moved to a
/// background isolate — dart:ui's text engine is not available there — so
/// the only defence is knowing how expensive it is and keeping it that way.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/paginator.dart';
import 'package:grimmic/core/textproc.dart';

void main() {
  late Document doc;

  setUpAll(() {
    final raw = loadFile(File('test/fixtures/book.epub'));
    doc = parseDocument(raw);
  });

  test('a real book is measurable, and we know how long it takes', () {
    expect(doc.display.length, greaterThan(100000),
        reason: 'a small fixture would prove nothing');

    const style = TextStyle(fontSize: 19, height: 1.5, fontFamily: 'Crimson');
    const box = Size(380, 700); // a phone page

    final watch = Stopwatch()..start();
    final pages = paginate(text: doc.display, style: style, page: box);
    watch.stop();

    // ignore: avoid_print
    print('paginated ${doc.display.length} chars into ${pages.pageCount} '
        'pages in ${watch.elapsedMilliseconds} ms');

    expect(pages.pageCount, greaterThan(50));
    // A frame is 16 ms. Anything over about a second is a visible hang on
    // every open and every font change, and would need breaking up.
    expect(watch.elapsedMilliseconds, lessThan(1000),
        reason: 'pagination now costs ${watch.elapsedMilliseconds} ms on the '
            'UI thread, which the reader will see as a freeze');
  });

  test('a font change repaginates at the same cost, not worse', () {
    const a = TextStyle(fontSize: 19, height: 1.5, fontFamily: 'Crimson');
    const b = TextStyle(fontSize: 24, height: 1.7, fontFamily: 'Cardo');
    const box = Size(380, 700);

    paginate(text: doc.display, style: a, page: box); // warm
    final watch = Stopwatch()..start();
    paginate(text: doc.display, style: b, page: box);
    watch.stop();
    // ignore: avoid_print
    print('repaginated after a font change in ${watch.elapsedMilliseconds} ms');
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });

  group('measuring a slice at a time', () {
    const style = TextStyle(fontSize: 19, height: 1.5, fontFamily: 'Crimson');
    const box = Size(380, 700);

    test('no single slice is long enough to drop a frame', () {
      final run = PaginationRun(text: doc.display, style: style, page: box);
      final costs = <int>[];
      while (!run.done) {
        final watch = Stopwatch()..start();
        run.step(budget: const Duration(milliseconds: 6));
        watch.stop();
        costs.add(watch.elapsedMilliseconds);
      }
      final first = costs.first;
      final rest = costs.skip(1).toList();
      final worst = rest.reduce((a, b) => a > b ? a : b);
      // ignore: avoid_print
      print('measured in ${costs.length} slices, first ${first}ms, '
          'worst thereafter ${worst}ms');

      final sorted = List.of(costs)..sort();
      final median = sorted[sorted.length ~/ 2];

      expect(costs.length, greaterThan(5), reason: 'it did not slice at all');
      // The typical slice has to fit in a frame; that is the whole point.
      expect(median, lessThan(16),
          reason: 'the usual slice costs ${median}ms, which is a dropped '
              'frame every time');
      // Any single slice may overrun — the first pays to warm the text
      // engine, and a garbage collection can land anywhere — but none of
      // them may come near the cost of measuring the whole book, which is
      // what used to happen in one go on every open and every font change.
      expect(worst, lessThan(200),
          reason: 'a ${worst}ms slice is the freeze all over again');
      expect(first, lessThan(200));
    });

    test('slicing finds exactly the same breaks as doing it all at once', () {
      final whole = paginate(text: doc.display, style: style, page: box);
      final run = PaginationRun(text: doc.display, style: style, page: box);
      while (!run.done) {
        run.step(budget: const Duration(milliseconds: 2));
      }
      expect(run.result.breaks, whole.breaks,
          reason: 'a page must not move because of WHEN it was measured');
      expect(run.result.signature, whole.signature);
    });

    test('breaks already found are final, so a page cannot shift later', () {
      final run = PaginationRun(text: doc.display, style: style, page: box);
      run.step(budget: const Duration(milliseconds: 4));
      final early = List.of(run.result.breaks);
      expect(early.length, greaterThan(1));
      while (!run.done) {
        run.step(budget: const Duration(milliseconds: 4));
      }
      expect(run.result.breaks.take(early.length), early,
          reason: 'the reader would be on page 12 and find themselves on 11');
    });

    test('it says when it has reached a given place in the book', () {
      final run = PaginationRun(text: doc.display, style: style, page: box);
      final target = doc.display.length ~/ 2;
      expect(run.reaches(target), isFalse);
      while (!run.done && !run.reaches(target)) {
        run.step(budget: const Duration(milliseconds: 4));
      }
      expect(run.reaches(target), isTrue);
      // and the page containing it is already knowable
      final at = run.result.pageOf(target);
      final (start, end) = run.result.rangeFor(at, doc.display.length);
      expect(target, greaterThanOrEqualTo(start));
      expect(target, lessThanOrEqualTo(end));
    });

    test('an empty book is done before it starts', () {
      final run = PaginationRun(text: '', style: style, page: box);
      expect(run.done, isTrue);
      expect(run.step(), isTrue);
      expect(run.fraction, 1);
    });
  });
}
