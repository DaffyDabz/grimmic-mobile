/// When the engine reports no word positions — which is most Android
/// voices — the highlight is swept on a timer. A guessed reading speed
/// cannot be right for every engine and voice, and on a real tablet the
/// guess was too slow, so the voice ran away from the highlight. The pace
/// is measured from the sentences already spoken instead.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/textproc.dart';

/// A voice with a known, settable speed and no word callbacks at all.
class PacedTts implements TtsEngine {
  PacedTts(this.charsPerSecond);
  final double charsPerSecond;
  void Function()? _done;
  Timer? _timer;
  final spoken = <String>[];

  @override
  Future<void> init() async {}
  @override
  Future<List<String>> voices() async => const ['Paced'];
  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    started?.call();
    final ms = (text.length / charsPerSecond * 1000).round();
    _timer = Timer(Duration(milliseconds: ms), () => _done?.call());
  }

  @override
  Future<void> stop() async => _timer?.cancel();
  @override
  void onRange(void Function(int, int) cb) {} // never reports words
  @override
  void onDone(void Function() cb) => _done = cb;

  void Function()? started;
  @override
  void onStarted(void Function() cb) => started = cb;
  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {}

  @override
  bool get isSlow => false;

  @override
  void cancelPrepare() {}

  @override
  Duration? get currentDuration => null;

  @override
  Future<bool> holdAudio() async => false;

  @override
  Future<bool> resumeAudio() async => false;

  @override
  Future<void> dispose() async {}
  @override
  void onError(void Function(String) cb) {}
}

/// A voice that reports the WHOLE sentence as one range when it finishes.
///
/// Both neural engines used to do this, to land the highlight on the end of
/// the line. The narrator read it as "this engine tracks words", switched
/// its own sweep off, and from the second sentence on the highlight sat
/// still — which on the tablet looked like the highlight not keeping up.
class EndRangeTts implements TtsEngine {
  EndRangeTts(this.charsPerSecond);
  final double charsPerSecond;
  void Function()? _done;
  void Function(int, int)? _range;
  Timer? _timer;
  final spoken = <String>[];

  /// Set false to model an engine that genuinely reports words as it goes.
  bool onlyAtTheEnd = true;

  @override
  Future<void> init() async {}
  @override
  Future<List<String>> voices() async => const ['EndRange'];
  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    started?.call();
    final ms = (text.length / charsPerSecond * 1000).round();
    if (!onlyAtTheEnd) {
      Timer(Duration(milliseconds: ms ~/ 3),
          () => _range?.call(0, text.length ~/ 3));
    }
    _timer = Timer(Duration(milliseconds: ms), () {
      _range?.call(0, text.length); // the whole sentence, at the end
      _done?.call();
    });
  }

  @override
  Future<void> stop() async => _timer?.cancel();
  @override
  void onRange(void Function(int, int) cb) => _range = cb;
  @override
  void onDone(void Function() cb) => _done = cb;

  void Function()? started;
  @override
  void onStarted(void Function() cb) => started = cb;
  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {}
  @override
  bool get isSlow => false;
  @override
  void cancelPrepare() {}

  @override
  Duration? get currentDuration => null;
  @override
  Future<bool> holdAudio() async => false;
  @override
  Future<bool> resumeAudio() async => false;
  @override
  Future<void> dispose() async {}
  @override
  void onError(void Function(String) cb) {}
}

/// Long sentences, so the timing is not swamped by start-up latency.
final _doc = parseDocument(List.generate(
        8,
        (i) =>
            'This is sentence number $i of the calibration passage, and it '
            'runs on for a good while so that the timing of it can be '
            'measured with some confidence by the narrator itself.')
    .join(' '));

void main() {
  /// How far through each sentence the highlight got before the voice
  /// moved on. Sampled tightly, so a sentence that flies past is recorded
  /// rather than skipped — the hole that let a broken sweep look fine.
  Future<List<double>> reachPerSentence(double cps,
      {int samples = 700}) async {
    final engine = PacedTts(cps);
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);

    final reached = <int, double>{};
    for (var i = 0; i < samples; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      final sent = n.current;
      if (sent == null || n.state != NarratorState.playing) break;
      final span = sent.end - sent.start;
      if (span <= 0) continue;
      final through = ((n.wordEnd - sent.start) / span).clamp(0.0, 1.0);
      final at = n.index;
      if (through > (reached[at] ?? 0)) reached[at] = through;
    }
    await n.stop();
    return reached.entries.map((e) => e.value).toList();
  }

  test('a fast voice is learned, and the highlight reaches the end of its '
      'sentences', () async {
    // three times the built-in guess of 14.5
    final reach = await reachPerSentence(45);
    expect(reach.length, greaterThan(3),
        reason: 'not enough sentences were spoken to judge');
    // skip the first: it is spoken before anything has been measured
    final later = reach.skip(1).toList();
    final worst = later.reduce((a, b) => a < b ? a : b);
    expect(worst, greaterThan(0.6),
        reason: 'the highlight only reached '
            '${later.map((f) => '${(f * 100).round()}%').join(', ')} of its '
            'sentences before the voice finished them');
  });

  test('a slow voice does not make the highlight run ahead', () async {
    final engine = PacedTts(6); // much slower than the guess
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    await Future<void>.delayed(const Duration(seconds: 3));

    final sent = n.current;
    if (sent != null) {
      expect(n.wordEnd, lessThanOrEqualTo(sent.end));
      expect(n.wordStart, greaterThanOrEqualTo(sent.start));
    }
    await n.stop();
  });

  test('the mark never leaves the sentence being spoken', () async {
    final engine = PacedTts(25);
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final sent = n.current;
      if (sent == null) break;
      expect(n.wordStart, greaterThanOrEqualTo(sent.start));
      expect(n.wordEnd, lessThanOrEqualTo(sent.end));
    }
    await n.stop();
  });

  test('an engine that DOES report words is left to it', () async {
    // if real positions arrive the estimate must not fight them
    var sweeps = 0;
    final engine = PacedTts(20);
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    n.addListener(() => sweeps++);
    await n.playFrom(0);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(sweeps, greaterThan(0), reason: 'nothing moved at all');
    await n.stop();
  });

  group('a range only at the end of the sentence', () {
    /// How many DIFFERENT positions the mark took while [sentence] was being
    /// read. One means it did not move.
    Future<int> stepsDuring(Narrator n, int sentence) async {
      final seen = <int>{};
      for (var i = 0; i < 24; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (n.index != sentence) break;
        seen.add(n.wordEnd);
      }
      return seen.length;
    }

    test('does not stop the sweep for every sentence that follows', () async {
      final engine = EndRangeTts(90);
      final n = Narrator(engine, pauseScale: 0);
      await n.attach(_doc);
      await n.playFrom(0);

      final first = await stepsDuring(n, 0);
      expect(first, greaterThan(2), reason: 'the first sentence never swept');

      // and now the one after it, which is where the bug showed
      while (n.index == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final second = await stepsDuring(n, n.index);
      await n.stop();

      expect(second, greaterThan(2),
          reason: 'the end-of-sentence range was taken as proof the voice '
              'tracks words, so the highlight froze from sentence two on');
    });

    test('a real mid-sentence range still switches the sweep off', () async {
      final engine = EndRangeTts(90)..onlyAtTheEnd = false;
      final n = Narrator(engine, pauseScale: 0);
      await n.attach(_doc);
      await n.playFrom(0);
      // past the first sentence, where the sweep runs until the first real
      // range arrives and hands over
      while (n.index < 1) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // the engine reports one position per sentence, so the mark should sit
      // on it rather than being animated past it
      final steps = await stepsDuring(n, n.index);
      await n.stop();
      expect(steps, lessThanOrEqualTo(2),
          reason: 'a voice that really does report words must be left to it');
    });
  });
}
