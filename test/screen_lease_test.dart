/// The screen is held awake on a LEASE, not a grant.
///
/// Reported 2026-08-14: the phone ran hot and died fast after long
/// listening sessions. The reader keeps the screen on so the word
/// highlight can be watched — and the condition was purely about state
/// (playing, mimic mode, follow on), never about time. All of those are
/// true for a whole audiobook, so a phone put down after a minute kept its
/// screen lit for hours. On a phone the display outdraws everything else
/// in the app, synthesising the speech included.
///
/// The rule now: hold it while somebody is plausibly looking, let it go
/// when nobody has touched it for a while, take it back on the next touch.
/// The reading itself never stops — only the screen gives up.
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// The decision the reader makes, lifted out so it can be exercised
/// without a phone, a voice, or a book.
class ScreenLease {
  ScreenLease({required this.lease});

  final Duration lease;

  bool eligible = false; // playing && mimic && follow on
  bool watching = true; // somebody touched it recently
  bool awake = false;
  int enables = 0;
  int disables = 0;

  DateTime? _until;

  void update(DateTime now) {
    if (_until != null && !now.isBefore(_until!)) {
      watching = false;
      _until = null;
    }
    final want = eligible && watching;
    if (want != awake) {
      awake = want;
      want ? enables++ : disables++;
      // the lease starts when the screen is CLAIMED, and only then —
      // renewing it here, on every narrator tick, is the mistake that
      // makes the deadline unreachable
      _until = want ? now.add(lease) : null;
    }
  }

  void touch(DateTime now) {
    watching = true;
    if (awake) {
      _until = now.add(lease);
    } else {
      update(now);
    }
  }
}

void main() {
  final t0 = DateTime(2026, 8, 14, 12);
  ScreenLease fresh() => ScreenLease(lease: const Duration(minutes: 3));

  test('playing with follow on holds the screen', () {
    final s = fresh()..eligible = true;
    s.update(t0);
    expect(s.awake, isTrue);
  });

  test('not playing never holds it', () {
    final s = fresh();
    s.update(t0);
    expect(s.awake, isFalse);
    expect(s.enables, 0);
  });

  test('it lets go once nobody has touched it', () {
    final s = fresh()..eligible = true;
    s.update(t0);
    expect(s.awake, isTrue);
    s.update(t0.add(const Duration(minutes: 4)));
    expect(s.awake, isFalse,
        reason: 'this is the fix: a phone put down stops lighting itself');
  });

  test('a touch takes it back', () {
    final s = fresh()..eligible = true;
    s.update(t0);
    s.update(t0.add(const Duration(minutes: 4)));
    expect(s.awake, isFalse);
    s.touch(t0.add(const Duration(minutes: 5)));
    expect(s.awake, isTrue, reason: 'they picked it up again');
  });

  test('touching keeps it awake indefinitely while being watched', () {
    final s = fresh()..eligible = true;
    var now = t0;
    s.update(now);
    for (var i = 0; i < 20; i++) {
      now = now.add(const Duration(minutes: 2)); // inside the lease
      s.touch(now);
      expect(s.awake, isTrue, reason: 'gave up while being watched, at $i');
    }
  });

  test('the reading is never what gets stopped', () {
    // the lease only ever moves `awake`; `eligible` (i.e. playback) is
    // untouched by it expiring
    final s = fresh()..eligible = true;
    s.update(t0);
    s.update(t0.add(const Duration(minutes: 30)));
    expect(s.awake, isFalse);
    expect(s.eligible, isTrue,
        reason: 'the book must keep being read aloud with the screen off');
  });

  test('it does not thrash the system call', () {
    final s = fresh()..eligible = true;
    var now = t0;
    for (var i = 0; i < 50; i++) {
      now = now.add(const Duration(seconds: 10));
      s.update(now); // the narrator ticks constantly
    }
    expect(s.enables, 1, reason: 'enabled once, not once per tick');
    expect(s.disables, 1, reason: 'and released exactly once');
  });

  test('pausing releases it immediately, without waiting for the lease', () {
    final s = fresh()..eligible = true;
    s.update(t0);
    expect(s.awake, isTrue);
    s.eligible = false;
    s.update(t0.add(const Duration(seconds: 1)));
    expect(s.awake, isFalse);
  });

  test('a real timer fires the release', () {
    // the same shape as the widget's Timer, without a widget
    fakeAsync((async) {
      var released = false;
      Timer? lease;
      void renew() {
        lease?.cancel();
        lease = Timer(const Duration(minutes: 3), () => released = true);
      }

      renew();
      async.elapse(const Duration(minutes: 2));
      expect(released, isFalse);
      renew(); // a touch
      async.elapse(const Duration(minutes: 2));
      expect(released, isFalse, reason: 'the touch pushed it back');
      async.elapse(const Duration(minutes: 2));
      expect(released, isTrue);
      lease?.cancel();
    });
  });
}
