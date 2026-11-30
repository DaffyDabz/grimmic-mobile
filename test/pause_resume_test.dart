/// Pausing must not throw the sentence away.
///
/// With a neural voice a sentence runs fifteen to thirty seconds. Stopping
/// and re-speaking meant that pausing to answer the door cost you the whole
/// line again on the way back, and — worse with a slow voice — another full
/// render of it.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/textproc.dart';

/// A voice that can hold a line where it is, as the neural ones can.
class HoldingTts implements TtsEngine {
  final spoken = <String>[];
  int holds = 0;
  int resumes = 0;
  bool canHold = true;
  bool stopped = false;
  void Function()? _done;

  @override
  Future<void> init() async {}
  @override
  Future<List<String>> voices() async => const ['Holding'];
  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    started?.call();
    // never finishes on its own: these tests are about the transport
  }

  @override
  Future<void> stop() async => stopped = true;

  @override
  Future<bool> holdAudio() async {
    if (!canHold) return false;
    holds++;
    return true;
  }

  @override
  Future<bool> resumeAudio() async {
    if (!canHold) return false;
    resumes++;
    return true;
  }

  void finish() => _done?.call();

  @override
  void onRange(void Function(int, int) cb) {}
  void Function()? started;
  @override
  void onStarted(void Function() cb) => started = cb;
  @override
  void onDone(void Function() cb) => _done = cb;
  @override
  void onError(void Function(String) cb) {}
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
  Future<void> dispose() async {}
}

final _doc = parseDocument(
    'The first sentence is a reasonably long one so that pausing part way '
    'through it is a thing a listener might plausibly do. The second one '
    'follows it. A third ends the paragraph.');

void main() {
  test('pausing holds the line rather than stopping the voice', () async {
    final engine = HoldingTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    expect(engine.spoken, hasLength(1));

    await n.pause();
    expect(n.state, NarratorState.paused);
    expect(engine.holds, 1);
    expect(engine.stopped, isFalse,
        reason: 'stopping is what threw the sentence away');
  });

  test('resuming carries on, it does not read the line again', () async {
    final engine = HoldingTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    await n.pause();
    await n.toggle();

    expect(n.state, NarratorState.playing);
    expect(engine.resumes, 1);
    expect(engine.spoken, hasLength(1),
        reason: 'saying it a second time is the whole sentence over again, '
            'and with a slow voice another full render of it');
  });

  test('a voice that cannot hold is stopped and asked again', () async {
    final engine = HoldingTts()..canHold = false;
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    await n.pause();
    expect(engine.stopped, isTrue);

    await n.toggle();
    expect(engine.spoken, hasLength(2),
        reason: 'with nothing held, the line has to be said again');
  });

  test('skipping away abandons the held line', () async {
    final engine = HoldingTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    await n.pause();
    await n.skip(1);
    await n.toggle();

    expect(engine.resumes, 0,
        reason: 'the held audio belongs to a sentence we have left');
    expect(engine.spoken.last, _doc.sentences[1].speak);
  });

  test('the lock screen pausing is reflected without stopping anything',
      () async {
    final engine = HoldingTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);

    // the player has already paused itself; this is the narrator finding out
    n.noteRemoteTransport(false);
    expect(n.state, NarratorState.paused);
    expect(engine.stopped, isFalse);
    expect(engine.holds, 0, reason: 'it is already held; asking again is a bug');

    n.noteRemoteTransport(true);
    expect(n.state, NarratorState.playing);
    expect(engine.spoken, hasLength(1), reason: 'it never stopped speaking');
  });

  test('pressing play in the app after a lock-screen pause carries on',
      () async {
    final engine = HoldingTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(_doc);
    await n.playFrom(0);
    n.noteRemoteTransport(false);

    await n.toggle();
    expect(engine.resumes, 1);
    expect(engine.spoken, hasLength(1));
  });
}
