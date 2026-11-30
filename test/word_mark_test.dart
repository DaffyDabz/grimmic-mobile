/// Placing the spoken word on the page.
///
/// The engine reports offsets into the SPEAK text, which is not the display
/// text — normalisation expands "%" into " percent", turns an em dash into
/// a comma, and so on. Scaling by the length ratio drifts further off as a
/// sentence goes on, which showed up on a real device as the word highlight
/// trailing the voice.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/narrator.dart';
import 'package:grimmic/core/textproc.dart';

class ManualTts implements TtsEngine {
  void Function(int, int)? range;
  void Function()? done;
  final spoken = <String>[];

  @override
  Future<void> init() async {}
  @override
  Future<List<String>> voices() async => const ['Manual'];
  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {}
  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    started?.call();
  }
  @override
  Future<void> stop() async {}
  @override
  void onRange(void Function(int, int) cb) => range = cb;
  @override
  void onDone(void Function() cb) => done = cb;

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

void main() {
  /// Walk a sentence word by word the way a real engine does, and check the
  /// mark lands on the same word in the display text every time.
  Future<void> walk(String source, {String? expectSentence}) async {
    final doc = parseDocument(source);
    final engine = ManualTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(doc);

    final i = doc.sentences.indexWhere((s) =>
        expectSentence == null || s.text.contains(expectSentence));
    expect(i, greaterThanOrEqualTo(0));
    await n.playFrom(i);
    final sent = doc.sentences[i];

    // every word of the SPEAK text, in order, as the engine would report
    final speak = sent.speak;
    for (final m in RegExp(r'\S+').allMatches(speak)) {
      final word = m.group(0)!.replaceAll(RegExp(r'[^\w’-]'), '');
      if (word.length < 3) continue;
      engine.range!(m.start, m.end);

      final marked = doc.display.substring(n.wordStart, n.wordEnd);
      expect(n.wordStart, greaterThanOrEqualTo(sent.start));
      expect(n.wordEnd, lessThanOrEqualTo(sent.end));
      // the mark should land on the word itself, not near it
      if (sent.text.contains(word)) {
        expect(marked.contains(word), isTrue,
            reason: 'engine said "$word" at ${m.start}-${m.end}, but the '
                'page marked "$marked"');
      }
    }
    await n.stop();
  }

  test('a plain sentence tracks word for word', () async {
    await walk('Dorothy lived in the midst of the great Kansas prairies, '
        'with Uncle Henry, who was a farmer, and Aunt Em, who was the '
        'farmer wife.');
  });

  test('a sentence whose speak text is LONGER still tracks', () async {
    // "%" becomes " percent", so speak is longer than display and a ratio
    // scale drifts badly by the end of the sentence
    await walk('The share rose by 60% before noon and then fell again by '
        '15% in the afternoon, which surprised the analysts considerably.');
  });

  test('an em dash sentence tracks', () async {
    await walk('And, after all, what is the good of seeking for the reason '
        'of charm?—it is there, plainly, for anybody who cares to look.');
  });

  test('the mark never runs outside the sentence', () async {
    final doc = parseDocument(
        'First sentence here. Second sentence follows it. Third one ends.');
    final engine = ManualTts();
    final n = Narrator(engine, pauseScale: 0);
    await n.attach(doc);
    await n.playFrom(1);
    final sent = doc.sentences[1];

    // absurd ranges, as a misbehaving engine might send
    for (final (s, e) in [(0, 5), (900, 950), (-3, 2), (5, 4)]) {
      engine.range!(s, e);
      expect(n.wordStart, greaterThanOrEqualTo(sent.start));
      expect(n.wordEnd, lessThanOrEqualTo(sent.end));
      expect(n.wordEnd, greaterThanOrEqualTo(n.wordStart));
    }
    await n.stop();
  });
}
