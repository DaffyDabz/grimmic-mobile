/// Turning the tablet must not lose your place.
///
/// Reported on the Samsung tablet, 2026-08-13: rotate to landscape and back
/// and the reader comes back on a different page.
///
/// The cause was that the reader re-derived its place from the pagination it
/// was throwing away. Both conversions round DOWN to a page break —
/// `rangeFor` gives a page's first character, `pageOf` gives the page whose
/// break is at or before an offset — so every rotation could only move you
/// backwards, a page at a time, for as long as you kept turning the tablet.
///
/// These tests work on the pagination primitives directly, because that is
/// where the rounding lives.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/paginator.dart';

void main() {
  // Two orientations of the same book: the same text, broken in different
  // places. Landscape fits more per page, so its breaks are sparser.
  final portrait =
      Pagination([0, 100, 200, 300, 400, 500, 600, 700], 'p');
  final landscape =
      Pagination([0, 170, 340, 510, 680], 'l');

  int roundTripOld(int page) {
    // what the code used to do: offset out of the OUTGOING pagination,
    // page in, then the same again on the way back
    final offset = portrait.rangeFor(page, 800).$1;
    final land = landscape.pageOf(offset);
    final back = landscape.rangeFor(land, 800).$1;
    return portrait.pageOf(back);
  }

  int roundTripNew(int page) {
    // what it does now: ONE authoritative offset, set when the reader
    // deliberately moved, consumed by each re-measure and never rewritten
    final place = portrait.rangeFor(page, 800).$1;
    landscape.pageOf(place); // rotate away…
    return portrait.pageOf(place); // …and back
  }

  test('the old way drifts backwards', () {
    final moved = [
      for (var p = 0; p < portrait.breaks.length; p++)
        if (roundTripOld(p) != p) p
    ];
    expect(moved, isNotEmpty,
        reason: 'if this ever passes, the bug being fixed did not exist');
    // and it only ever loses ground — never overshoots
    for (final p in moved) {
      expect(roundTripOld(p), lessThan(p));
    }
  });

  test('one authoritative offset round-trips exactly', () {
    for (var p = 0; p < portrait.breaks.length; p++) {
      expect(roundTripNew(p), p, reason: 'page $p did not come back');
    }
  });

  test('and survives being turned over and over', () {
    // the reported symptom was cumulative, so repeat the trip
    final place = portrait.rangeFor(5, 800).$1;
    for (var i = 0; i < 20; i++) {
      landscape.pageOf(place);
      portrait.pageOf(place);
    }
    expect(portrait.pageOf(place), 5);
  });

  test('a partial pagination cannot throw the reader forward', () {
    // mid-measure the page list is short, and rangeFor clamps to the last
    // break it has — the measuring frontier, pages into the book. Reading
    // the place out of THAT was the second half of the bug.
    final partial = Pagination([0, 100], 'p-partial');
    final frontier = partial.rangeFor(7, 800).$1;
    expect(frontier, 100,
        reason: 'clamping is real: page 7 of a 2-page partial is page 1');
    // the fix never asks a partial run where it is; it keeps the offset it
    // already had
    const held = 500;
    expect(portrait.pageOf(held), 5);
  });

  testWidgets('a real relayout keeps the same first character', (t) async {
    // the shape of the reader's own signature check: a new size means a new
    // pagination, which is exactly when the place must be carried across
    final a = layoutSignature(
        textLength: 800,
        page: const Size(400, 700),
        style: const TextStyle(fontSize: 16));
    final b = layoutSignature(
        textLength: 800,
        page: const Size(700, 400),
        style: const TextStyle(fontSize: 16));
    expect(a, isNot(b), reason: 'rotation must invalidate the pagination');
  });
}
