/// Mimic mode: the book read aloud, with the sentence lit and the words
/// tinting as they are spoken.
///
/// The engine is behind an interface for two reasons: tests need a narrator
/// that does not touch a platform channel, and the specific Kokoro voice will
/// eventually slot in beside the system one without the reader noticing.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'speech_shape.dart';
import 'textproc.dart';

/// Somewhere that can say a string and report progress through it.
abstract class TtsEngine {
  Future<void> init();
  Future<List<String>> voices();
  Future<void> configure({String? voice, double? rate, double? volume});

  /// Speak [text]. Completes when the utterance finishes or is stopped.
  Future<void> speak(String text);
  Future<void> stop();

  /// Character range within the CURRENT utterance being spoken.
  /// iOS reports this per word; some Android voices never do, in which case
  /// the reader simply highlights the whole sentence.
  void onRange(void Function(int start, int end) cb);

  /// Fired when sound actually STARTS, which is not when [speak] is called.
  /// A neural voice spends seconds making the audio first, and a highlight
  /// that starts moving at the request runs away into silence.
  void onStarted(void Function() cb);

  void onDone(void Function() cb);
  void onError(void Function(String message) cb);

  /// Sentences coming up shortly, so an engine that is slow to synthesise
  /// can get ahead. Ignored by engines that are already fast enough.
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {}

  /// True when this engine is slow enough that rendering a whole chapter in
  /// advance is worth offering.
  bool get isSlow => false;

  /// Stop rendering ahead. Whatever is already done is kept.
  void cancelPrepare() {}

  /// Exactly how long the sentence now being spoken lasts.
  ///
  /// Null from an engine that streams and cannot know — the system voice
  /// starts talking before it has finished deciding. An engine that
  /// synthesises a whole sentence first DOES know, to the sample, and a
  /// measured length beats any estimate: guessing from a character count
  /// is right on average and wrong on every particular sentence, which
  /// reads as a highlight that is sometimes ahead and sometimes behind.
  Duration? get currentDuration => null;

  /// Hold the sentence being spoken exactly where it is, so it can be
  /// carried on rather than started again.
  ///
  /// False from an engine that cannot: the system voice has no way to stop
  /// half way and pick up the same word later, so the caller falls back to
  /// stopping and re-speaking the line.
  Future<bool> holdAudio() async => false;

  /// Carry on from where [holdAudio] stopped. False if it could not.
  Future<bool> resumeAudio() async => false;

  /// Let go of everything native this engine holds.
  ///
  /// Not optional for the neural voices: the model is three hundred
  /// megabytes and lives on the far side of a platform channel, where the
  /// garbage collector cannot reach it. An engine that is dropped without
  /// this stays loaded for the life of the process.
  Future<void> dispose() async {}
}

/// The platform's own narrator.
class SystemTts implements TtsEngine {
  SystemTts() : _tts = FlutterTts();

  final FlutterTts _tts;
  void Function(int, int)? _range;
  void Function()? _done;
  void Function(String)? _error;

  void Function()? _started;

  @override
  void onStarted(void Function() cb) => _started = cb;

  @override
  bool get isSlow => false;

  @override
  void cancelPrepare() {}

  /// It starts talking before it has finished deciding, so it does not
  /// know how long the sentence will take.
  @override
  Duration? get currentDuration => null;

  /// The system voice has no way to stop half way and pick up the same word
  /// later, so the reader is stopped and the line said again.
  @override
  Future<bool> holdAudio() async => false;

  @override
  Future<bool> resumeAudio() async => false;

  @override
  Future<void> dispose() async => _tts.stop();

  @override
  Future<void> init() async {
    await _tts.awaitSpeakCompletion(true);
    // Pin the language. This asked for no language at all, so it read in
    // whatever the device happened to default to — and a device with no
    // default set reads English text with another language's mouth, which
    // is exactly as wrong as it sounds. British first, since the books and
    // the neural voices are, then American, then whatever exists.
    for (final want in const ['en-GB', 'en-US', 'en']) {
      try {
        final ok = await _tts.isLanguageAvailable(want);
        if (ok == true || ok == 1) {
          await _tts.setLanguage(want);
          break;
        }
      } catch (_) {
        // some platforms have no such query; setting it is still worth a try
        try {
          await _tts.setLanguage(want);
          break;
        } catch (_) {}
      }
    }
    _tts.setProgressHandler((text, start, end, word) {
      _range?.call(start, end);
    });
    _tts.setCompletionHandler(() => _done?.call());
    _tts.setCancelHandler(() => _done?.call());
    _tts.setErrorHandler((msg) => _error?.call('$msg'));
  }

  @override
  Future<List<String>> voices() async {
    try {
      final raw = await _tts.getVoices as List<dynamic>?;
      if (raw == null) return const [];
      return raw
          .map((v) => (v is Map ? v['name']?.toString() : v.toString()) ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {
    if (rate != null) {
      // flutter_tts takes 0..1 where ~0.5 is normal speech
      await _tts.setSpeechRate((rate * 0.5).clamp(0.0, 1.0));
    }
    if (volume != null) await _tts.setVolume(volume.clamp(0.0, 1.0));
    if (voice != null && voice.isNotEmpty) {
      try {
        await _tts.setVoice({'name': voice, 'locale': 'en-US'});
      } catch (_) {
        // a voice that is not installed must not stop playback
      }
    }
  }

  @override
  Future<void> speak(String text) {
    // the system voice starts more or less at once
    _started?.call();
    return _tts.speak(text);
  }

  @override
  Future<void> stop() => _tts.stop();

  @override
  void onRange(void Function(int start, int end) cb) => _range = cb;

  @override
  void onDone(void Function() cb) => _done = cb;

  @override
  void onError(void Function(String message) cb) => _error = cb;

  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {
    // the system voice is already faster than it speaks
    onProgress?.call(upcoming.length, upcoming.length);
  }
}

enum NarratorState { idle, playing, paused }

/// Walks a document sentence by sentence and reports where the voice is.
class Narrator extends ChangeNotifier {
  Narrator(this.engine, {this.pauseScale = 1.0});

  TtsEngine engine;

  /// Change voice without losing the reader's place.
  ///
  /// The neural voice takes a moment to load, so the reader starts on the
  /// system one and is moved across when the real voice is ready.
  Future<void> swapEngine(TtsEngine next) async {
    if (identical(next, engine)) return;
    final wasPlaying = state == NarratorState.playing;
    await stop();
    final old = engine;
    engine = next;
    // the one being replaced is holding a native session; letting go of the
    // reference is not letting go of the memory
    unawaited(old.dispose());
    _wired = false;
    _engineReportsRanges = false;
    _observedCps = _charsPerSecond;
    _measured = 0;
    final doc = _doc;
    if (doc != null) await attach(doc);
    if (wasPlaying) await playFrom(index);
  }

  /// Multiplier on the per-sentence pause. Tests set it to 0 so they do not
  /// spend a real second waiting after every heading.
  final double pauseScale;

  Document? _doc;
  NarratorState state = NarratorState.idle;
  int index = 0; // sentence being spoken
  int wordStart = 0; // char offsets INTO THE DOCUMENT
  int wordEnd = 0;
  String error = '';

  bool _wired = false;
  bool _stopping = false;

  Sentence? get current {
    final d = _doc;
    if (d == null || index < 0 || index >= d.sentences.length) return null;
    return d.sentences[index];
  }

  Future<void> attach(Document doc) async {
    final firstTime = _doc == null;
    _doc = doc;
    if (!firstTime) _prepareAhead();
    if (_wired) return;
    _wired = true;
    await engine.init();
    engine.onRange((s, e) {
      final sent = current;
      if (sent == null) return;
      // A real range beats the estimate — but only a range that arrives
      // PART WAY through counts as one. A voice that reports the whole
      // sentence at the end is not tracking words, and taking it for one
      // silently disabled the sweep for every sentence that followed.
      if (e < sent.speak.length) {
        _cancelSweep();
        _engineReportsRanges = true;
      }
      _markWord(sent, s, e);
      notifyListeners();
    });
    engine.onStarted(_onStarted);
    engine.onDone(() {
      if (_stopping || state != NarratorState.playing) return;
      _failures = 0;
      _calibrate();
      _advance();
    });
    engine.onError((m) {
      error = m;
      notifyListeners();
      // One sentence the engine choked on must not end the session. Report
      // it and carry on, as the desktop does by substituting silence.
      if (_stopping || state != NarratorState.playing) {
        state = NarratorState.idle;
        notifyListeners();
        return;
      }
      _failures += 1;
      if (_failures > 8) {
        state = NarratorState.idle;
        notifyListeners();
        return;
      }
      _advance();
    });
  }

  /// Place the word the engine is saying onto the DISPLAY text.
  ///
  /// The range comes back as offsets into the SPEAK text, which is not the
  /// display text — normalisation expands "%" to " percent", turns an em
  /// dash into a comma, and so on, so the two drift apart as a sentence
  /// goes on. Scaling by the length ratio put the highlight visibly behind
  /// the voice. Instead, take the actual word the engine names and find
  /// THAT word in the display text, near where the ratio suggests.
  void _markWord(Sentence sent, int s, int e) {
    final speak = sent.speak;
    final span = sent.end - sent.start;
    final scale = speak.isEmpty ? 1.0 : span / speak.length;

    var guessStart =
        (sent.start + (s * scale)).round().clamp(sent.start, sent.end);
    var guessEnd =
        (sent.start + (e * scale)).round().clamp(guessStart, sent.end);

    final a = s.clamp(0, speak.length);
    final b = e.clamp(a, speak.length);
    final word = speak.substring(a, b).trim();
    if (word.isNotEmpty && word.length < 40) {
      // search a window around the guess, nearest match wins
      const slack = 40;
      final from = (guessStart - slack).clamp(sent.start, sent.end);
      final to = (guessStart + slack + word.length).clamp(from, sent.end);
      final hay = _doc!.display.substring(from, to);
      final at = hay.indexOf(word);
      if (at >= 0) {
        guessStart = from + at;
        guessEnd = (guessStart + word.length).clamp(guessStart, sent.end);
      }
    }
    wordStart = guessStart;
    // never let the mark run backwards inside a sentence
    wordEnd = guessEnd < wordEnd && wordStart >= sent.start && wordEnd <= sent.end
        ? wordEnd
        : guessEnd;
  }

  /// Consecutive failures, so a book that cannot be read at all stops
  /// instead of racing to the end sentence by sentence.
  int _failures = 0;

  /// The silence between sentences, in flight.
  Timer? _beat;
  Completer<void>? _beatDone;

  /// End the beat early. It completes rather than being dropped, so the
  /// waiting `_advance` resumes, sees the stop, and returns.
  void _cancelBeat() {
    _beat?.cancel();
    _beat = null;
    final done = _beatDone;
    _beatDone = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  Future<void> configure({String? voice, double? rate, double? volume}) {
    if (rate != null && rate != _rate) {
      // the voice is about to change speed, so what was measured at the old
      // speed no longer applies; scale it and let it re-settle
      if (_rate > 0) _observedCps = _observedCps * (rate / _rate);
      _rate = rate.clamp(0.25, 4.0);
    }
    return engine.configure(voice: voice, rate: rate, volume: volume);
  }

  Future<void> playFrom(int sentenceIndex) async {
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    index = sentenceIndex.clamp(0, d.sentences.length - 1);
    state = NarratorState.playing;
    error = '';
    _failures = 0;
    notifyListeners();
    await _speakCurrent();
  }

  Future<void> _speakCurrent() async {
    final sent = current;
    if (sent == null) {
      state = NarratorState.idle;
      notifyListeners();
      return;
    }
    wordStart = sent.start;
    wordEnd = sent.start;
    notifyListeners();
    // The sweep and the timing both start when SOUND does, not when the
    // sentence is asked for. A neural voice can spend fifteen seconds
    // making the audio, and a highlight that set off at the request would
    // have crossed the whole sentence before a word was heard.
    _pendingSweep = sent;
    // Last check before the point of no return.
    //
    // A stop can land between deciding to speak and the engine being asked
    // — _advance only re-checks after a between-sentence beat, and a
    // sentence with no beat never re-checks at all. It matters because the
    // engine treats being handed a sentence as a fresh start and clears the
    // stop it was just given, so one more line went out after everything
    // had been told to be quiet. On the tablet that was one sentence read
    // aloud over a silent page, in about one switch in three.
    if (_stopping || state != NarratorState.playing) return;
    await engine.speak(sent.speak);
  }

  /// The sentence waiting for its audio to start.
  Sentence? _pendingSweep;

  void _onStarted() {
    final sent = _pendingSweep;
    _pendingSweep = null;
    if (sent == null || state != NarratorState.playing) return;
    _utteranceBegan = DateTime.now();
    _startSweep(sent);
    // Only now. Asking for the next sentences BEFORE this one has started
    // put three renders in front of it — with a slow voice that is a minute
    // of silence before the first word, which reads as "it never played".
    _prepareAhead();
  }

  /// Opening guess at reading speed, in speak-text characters per second.
  /// Only used until a real sentence has been timed.
  static const double _charsPerSecond = 14.5;

  /// What the voice ACTUALLY reads at.
  ///
  /// A guessed constant cannot be right: every engine and voice differs,
  /// and the rate a device applies to a given setting is not knowable from
  /// here. On a real tablet the guess was too slow and the highlight
  /// trailed the voice. So time each sentence and pace the next one with
  /// what was measured.
  double _observedCps = _charsPerSecond;

  /// How many sentences have been timed. See [_calibrate].
  int _measured = 0;
  DateTime? _utteranceBegan;

  void _calibrate() {
    final started = _utteranceBegan;
    final sent = current;
    _utteranceBegan = null;
    if (started == null || sent == null) return;
    // short sentences are dominated by the engine's own start-up latency
    if (sent.speak.length < 45) return;
    final seconds =
        DateTime.now().difference(started).inMilliseconds / 1000.0;
    if (seconds < 0.4) return;
    // Take the rests back out before working out the rate. A sentence of
    // three clauses carries most of a second of deliberate silence, and
    // counting that as slow speech would drag every later sentence.
    var resting = 0.0;
    for (final (_, rest) in splitClauses(sent.speak)) {
      resting += rest / (_rate <= 0 ? 1 : _rate);
    }
    final speaking = seconds - resting;
    if (speaking <= 0.2) return;
    final cps = sent.speak.length / speaking;
    if (cps < 3 || cps > 80) return; // nonsense; ignore it
    // ease towards the measurement rather than jumping, so one odd
    // sentence does not throw the pacing off
    // The first measurements REPLACE the guess rather than being blended
    // into it. Starting from 14.5 and easing 60% of the way each sentence
    // takes three or four sentences to arrive, and for those sentences the
    // highlight visibly trails a faster voice — which is exactly what a
    // reader notices and complains about.
    _measured++;
    _observedCps = _measured <= 2 ? cps : _observedCps * 0.4 + cps * 0.6;
  }

  Timer? _sweep;
  bool _engineReportsRanges = false;
  double _rate = 1.0;

  /// Move the highlight across the sentence on a timer.
  ///
  /// Most Android voices never report word ranges at all, so without this
  /// the follow-the-words highlight simply never moves — the setting looks
  /// broken. It also sidesteps a second problem: reported ranges are
  /// offsets into the SPEAK text, which normalisation has made a different
  /// length from the display text, so they have to be rescaled and the
  /// rescale is only ever approximate. The sweep works in display offsets.
  void _startSweep(Sentence sent) {
    _cancelSweep();
    if (_engineReportsRanges) return;
    final span = sent.end - sent.start;
    if (span <= 0) return;
    // Where the voice rests, so the highlight rests there too. A comma is
    // a real pause in the audio now, and a straight line through the
    // sentence drifts further ahead at every one of them.
    final shape = SpeechShape.of(sent.speak, _observedCps, rate: _rate);
    // If the engine made the audio it knows precisely how long it is. The
    // shape says where in the sentence the voice is at each FRACTION of
    // its time, so a true total makes it exact rather than average.
    final known = engine.currentDuration;
    final seconds = (known != null && known.inMilliseconds > 200
            ? known.inMilliseconds / 1000.0
            : shape.seconds)
        .clamp(0.25, 120.0);
    final started = DateTime.now();
    _sweep = Timer.periodic(const Duration(milliseconds: 70), (t) {
      if (state != NarratorState.playing || current != sent) {
        t.cancel();
        return;
      }
      final elapsed =
          DateTime.now().difference(started).inMilliseconds / 1000.0;
      final at = (elapsed / seconds).clamp(0.0, 1.0);
      final end = sent.start + (span * shape.charsAt(at)).round();
      if (end <= wordEnd) return; // never go backwards
      wordStart = sent.start;
      wordEnd = end.clamp(sent.start, sent.end);
      notifyListeners();
      if (at >= 1.0) t.cancel();
    });
  }

  void _cancelSweep() {
    _sweep?.cancel();
    _sweep = null;
  }

  Future<void> _advance() async {
    final d = _doc;
    if (d == null) return;
    // The pause profile the parser works out per sentence — a beat after a
    // sentence, longer after a paragraph, longest after a heading. Without
    // it a chapter title runs straight into the first line.
    final finished = current;
    final beat = (finished?.pauseAfter ?? 0) * pauseScale;
    if (beat > 0) {
      // Held so it can be cancelled: closing the book mid-beat must not
      // leave a timer that wakes up and speaks into a disposed narrator.
      _cancelBeat();
      final waited = Completer<void>();
      _beatDone = waited;
      _beat = Timer(Duration(milliseconds: (beat * 1000).round()), () {
        if (!waited.isCompleted) waited.complete();
      });
      await waited.future;
      if (_stopping || state != NarratorState.playing) return;
    }
    if (index + 1 >= d.sentences.length) {
      state = NarratorState.idle;
      notifyListeners();
      return;
    }
    index += 1;
    notifyListeners();
    _speakCurrent();
  }

  /// How many sentences to hand the engine in advance.
  ///
  /// THIS NUMBER IS A CPU BUDGET, not a buffer size.
  ///
  /// It was three, sized for a voice faster than speech, then raised to
  /// forty so a slow voice could build a long lead while the reader
  /// listened to the lead it already had. What that actually bought was an
  /// engine permanently behind its own target: with forty sentences always
  /// wanted, synthesis never reaches the end of its queue and never idles.
  /// Kokoro runs on the CPU by design, so the process simply pegs a core.
  ///
  /// iOS gives an app playing audio in the background 80% CPU averaged over
  /// 60 seconds. Grimmic sat at 84% and was killed by the watchdog three
  /// times in half an hour on 2026-08-17 — "48 seconds cpu time over 57
  /// seconds (84% cpu average), exceeding limit of 80% cpu over 60
  /// seconds", process killed, mid-chapter, with nothing thrown.
  ///
  /// A SHORT queue is what makes synthesis demand-paced: the engine fills
  /// it, stops, and only wakes when playback consumes one — so a voice that
  /// renders faster than it speaks spends the difference idle, and the
  /// average falls below the limit instead of sitting above it. Six is a
  /// lead of roughly half a minute of speech, which is more than enough to
  /// cover a stutter without ever running the engine flat out.
  ///
  /// A voice genuinely SLOWER than playback cannot be fixed by any lead —
  /// that is what prepareChapter is for, where the wait is explicit and the
  /// app is in the foreground rather than being judged as a background
  /// audio process.
  static const int lookahead = 6;

  /// Render everything from here to the end of the chapter, so a slow voice
  /// can then read it without stopping.
  ///
  /// This is the only way to listen continuously to a voice that cannot
  /// keep up: no amount of scheduling helps when generation is slower than
  /// playback, but if the work is all done first there is nothing left to
  /// wait for.
  Future<void> prepareChapter({
    void Function(int done, int total)? onProgress,
  }) async {
    final texts = chapterAhead();
    if (texts.isEmpty) return;
    await engine.prepare(texts, onProgress: onProgress);
  }

  /// Everything from where the reader is to the end of this chapter.
  List<String> chapterAhead() {
    final d = _doc;
    if (d == null) return const [];
    final texts = <String>[];
    for (var i = index; i < d.sentences.length; i++) {
      // stop at the next chapter, or this becomes "render the whole book"
      if (i > index && d.sentences[i].isHeading) break;
      final speak = d.sentences[i].speak;
      if (speak.trim().isNotEmpty) texts.add(speak);
    }
    return texts;
  }

  /// Call off a chapter render in progress.
  void cancelPrepare() => engine.cancelPrepare();

  /// The transport was operated from outside the app — the notification, the
  /// lock screen, a headphone button, a car.
  ///
  /// The audio has already done what was asked. This is the narrator
  /// catching up with it, and NOT stopping the engine: the sentence is held
  /// where it is, so resuming carries on mid-line instead of starting the
  /// line again.
  void noteRemoteTransport(bool playing) {
    if (playing) {
      if (state != NarratorState.paused) return;
      _held = false;
      state = NarratorState.playing;
    } else {
      if (state != NarratorState.playing) return;
      _cancelSweep();
      // the player has already stopped mid-line and is holding it
      _held = true;
      state = NarratorState.paused;
    }
    notifyListeners();
  }

  /// True when this voice is slow enough that rendering ahead is worth
  /// offering the reader.
  bool get voiceIsSlow => engine.isSlow;

  /// Tell the engine what is coming, so a slow voice can get ahead of the
  /// reading instead of leaving a gap before every sentence.
  /// Get ready for what the reader can SEE, not only for what is next.
  ///
  /// The queue ran forward from wherever the reading was. A reader looking
  /// at a page and tapping its fourth line was tapping something a long
  /// way down that queue, so it was made on demand while they waited —
  /// even though it had been on screen for a minute.
  void primeFrom(int sentenceIndex) {
    if (state == NarratorState.playing) return; // it is already ahead
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    final at = sentenceIndex.clamp(0, d.sentences.length - 1);
    final upcoming = <String>[];
    for (var i = at; i < at + lookahead && i < d.sentences.length; i++) {
      final speak = d.sentences[i].speak;
      if (speak.trim().isNotEmpty) upcoming.add(speak);
    }
    if (upcoming.isNotEmpty) unawaited(engine.prepare(upcoming));
  }

  void _prepareAhead() {
    final d = _doc;
    if (d == null) return;
    // While reading, the current sentence is already in hand and the next
    // is what matters. While stopped, the CURRENT one is the one about to
    // be tapped — leaving it out is what makes the first tap wait.
    final from = state == NarratorState.playing ? index + 1 : index;
    final upcoming = <String>[];
    for (var i = from; i < from + lookahead; i++) {
      if (i >= d.sentences.length) break;
      final speak = d.sentences[i].speak;
      if (speak.trim().isNotEmpty) upcoming.add(speak);
    }
    if (upcoming.isNotEmpty) unawaited(engine.prepare(upcoming));
  }

  /// True while a sentence is held part-said, waiting to be carried on.
  bool _held = false;

  Future<void> pause() async {
    if (state != NarratorState.playing) return;
    _cancelBeat();
    _cancelSweep();

    // Stand down BEFORE asking the engine anything.
    //
    // holdAudio is a round trip to the platform. The state used to change
    // only after it came back, so a sentence that finished inside that gap
    // found the narrator still "playing" — onDone advanced, and one more
    // line was spoken after the pause. Audible when leaving Mimic for the
    // page, which is silent and has nothing to stop it with.
    state = NarratorState.paused;
    notifyListeners();

    // Ask the engine to hold the line where it is first. A neural sentence
    // can run half a minute, and stopping meant hearing the whole of it
    // again on the way back.
    if (await engine.holdAudio()) {
      _held = true;
      return;
    }

    _stopping = true;
    await engine.stop();
    _stopping = false;
    notifyListeners();
  }

  Future<void> toggle() async {
    if (state == NarratorState.playing) {
      await pause();
      return;
    }
    if (_held) {
      // carry on mid-line rather than starting the sentence again
      _held = false;
      if (await engine.resumeAudio()) {
        state = NarratorState.playing;
        // the sweep's pacing is lost with the pause; the mark rejoins the
        // words at the next sentence rather than jumping about in this one
        notifyListeners();
        return;
      }
    }
    await playFrom(index);
  }

  Future<void> skip(int delta) async {
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    engine.cancelPrepare();
    final wasPlaying = state == NarratorState.playing;
    _stopping = true;
    _held = false; // a different sentence: nothing left to carry on from
    _cancelBeat();
    _cancelSweep();
    await engine.stop();
    _stopping = false;
    index = (index + delta).clamp(0, d.sentences.length - 1);
    if (wasPlaying) {
      await playFrom(index);
    } else {
      final s = current;
      wordStart = s?.start ?? 0;
      wordEnd = wordStart;
      notifyListeners();
    }
  }

  /// Read from [sentenceIndex] — starting, not just moving to it.
  ///
  /// Tapping a sentence means "read this one". It went through [jumpTo],
  /// which only carries on if the book was already being read, so tapping
  /// a line while stopped moved the marker and made no sound.
  Future<void> readFrom(int sentenceIndex) async {
    // whatever was being made for where we WERE is now waste, and the
    // sentence being asked for would queue up behind it
    engine.cancelPrepare();
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    _stopping = true;
    _held = false;
    _cancelBeat();
    _cancelSweep();
    await engine.stop();
    _stopping = false;
    await playFrom(sentenceIndex.clamp(0, d.sentences.length - 1));
  }

  Future<void> jumpTo(int sentenceIndex) async {
    // whatever was being made for where we WERE is now waste, and the
    // sentence being asked for would queue up behind it
    engine.cancelPrepare();
    final wasPlaying = state == NarratorState.playing;
    _stopping = true;
    _held = false;
    _cancelBeat();
    _cancelSweep();
    await engine.stop();
    _stopping = false;
    index = sentenceIndex;
    if (wasPlaying) {
      await playFrom(index);
    } else {
      final s = current;
      wordStart = s?.start ?? 0;
      wordEnd = wordStart;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    engine.cancelPrepare();
    _stopping = true;
    _held = false;
    _cancelBeat();
    _cancelSweep();
    state = NarratorState.idle;
    await engine.stop();
    _stopping = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _stopping = true;
    _cancelBeat();
    _cancelSweep();
    // Closing the book is the end of that chapter render's usefulness, and
    // without this it runs on to the end with no window, no progress and
    // nothing to stop it.
    engine.cancelPrepare();
    engine.stop();
    unawaited(engine.dispose());
    super.dispose();
  }
}
