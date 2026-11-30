/// A Piper voice, as a [TtsEngine], so Mimic mode cannot tell it from the
/// system narrator.
///
/// No word positions are reported: the model synthesises a whole sentence
/// at once and has nothing to say about where it is inside it. The Narrator
/// already handles that — it sweeps the highlight on a timer paced by the
/// speed it measures — so nothing extra is needed here.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../kokoro/kokoro_tts.dart' show AudioSink, Phonemizer;
import '../kokoro/piper.dart';
import '../kokoro/piper_session.dart';
import '../narrator.dart';
import '../speech_shape.dart';
import '../wav.dart';
import 'catalogue.dart';
import 'voice_store.dart';

class PiperTts implements TtsEngine {
  PiperTts({
    required this.voice,
    required this.store,
    required this.phonemizer,
    required this.sink,
    this.speaker = 0,
  });

  final VoiceInfo voice;
  final VoiceStore store;
  final Phonemizer phonemizer;
  final AudioSink sink;

  /// Which voice inside the model to read in. Several of the best Piper
  /// voices carry many: libritts_r has nine hundred narrators trained on
  /// read audiobooks, in one file.
  ///
  /// Not final: the narrator is an argument to each run, not a property of
  /// the loaded model, so auditioning nine hundred of them must not mean
  /// loading seventy-five megabytes nine hundred times.
  int speaker;

  set narrator(int to) {
    if (to == speaker) return;
    speaker = to;
    _ready.clear(); // everything prepared is in the old narrator's voice
  }

  PiperVoiceConfig? _config;
  PiperSession? _session;

  double _rate = 1.0;
  void Function()? _started;
  void Function()? _done;
  void Function(String)? _error;
  bool _stopping = false;

  /// Set when a sentence could not be spoken, so the reader can fall back.
  String lastError = '';

  bool get isReady => _session != null;

  @override
  Future<void> init() async {
    if (_session != null) return;
    if (!store.isInstalled(voice)) {
      throw VoiceDownloadException('${voice.name} is not on the device');
    }
    await phonemizer.load();
    final config = PiperVoiceConfig.fromJson(
        store.configFile(voice.key).readAsStringSync());
    _config = config;
    final session = PiperSession(store.modelFile(voice.key).path, config);
    await session.load();
    _session = session;
  }

  @override
  Future<List<String>> voices() async => [voice.key];

  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {
    if (rate != null && rate.clamp(0.5, 2.0) != _rate) {
      _rate = rate.clamp(0.5, 2.0);
      // length_scale is baked into what was made, so it is all wrong now
      _ready.clear();
    }
    if (volume != null) await sink.setVolume(volume.clamp(0.0, 1.0));
  }

  /// Which utterance is the current one.
  ///
  /// speak() sets `_stopping = false` on entry, so a tap arriving while the
  /// previous sentence was still being synthesised cleared the flag the
  /// previous call was about to check: BOTH went on to play, both reported
  /// done, and the book advanced twice for one tap. A counter cannot be
  /// cleared by a later call the way a flag can.
  int _gen = 0;

  @override
  Future<void> speak(String text) async {
    final gen = ++_gen;
    _stopping = false;
    final trimmed = text.trim();
    final session = _session;
    final config = _config;
    if (trimmed.isEmpty || session == null || config == null) {
      if (gen == _gen) _done?.call();
      return;
    }
    try {
      final wav = _ready.remove(trimmed) ?? await _synth(trimmed);
      if (_stopping || gen != _gen) return;
      if (wav == null || wav.isEmpty) {
        _done?.call();
        return;
      }
      _playing = _lengthOf(wav, config.sampleRate);
      _started?.call();
      // the next sentences, while this one is being heard
      unawaited(_fillAhead());
      await sink.play(wav);
    } catch (e) {
      lastError = '$e';
      if (gen == _gen) _error?.call('$e');
      return;
    }
    // No end-of-sentence range: the narrator reads one as proof that this
    // engine tracks words, and switches off its own sweep for the rest of
    // the book.
    if (!_stopping && gen == _gen) _done?.call();
  }

  /// Sentences already made, waiting to be asked for.
  ///
  /// Piper synthesises about four times faster than it speaks, but "faster"
  /// is not "already done": a sentence still took a second or two to appear
  /// after the one before it ended, which is a gap in every paragraph.
  /// Nothing rendered ahead on this path at all — prepare() was an empty
  /// method — so this is the queue that closes it.
  final Map<String, Uint8List> _ready = {};
  final Set<String> _making = {};
  List<String> _upcoming = const [];

  /// How far ahead to run, in SECONDS OF AUDIO rather than sentences.
  ///
  /// Two sentences was sized for a voice four times faster than speech. A
  /// heavier one runs at about twice real time, so staying one step ahead
  /// is losing ground from the first sentence: it needs to build a lead
  /// while the reader is listening to the lead it already has.
  ///
  /// Ninety seconds is about forty-five seconds of making, spread over a
  /// minute and a half of listening, and holds roughly four megabytes.
  static const double readyAheadSeconds = 90;

  /// Never hold more than this many sentences, however short they are.
  static const int readyAheadMost = 40;

  /// Seconds of audio waiting to be heard.
  double get _readySeconds {
    final rate = _config?.sampleRate ?? 22050;
    var bytes = 0;
    for (final w in _ready.values) {
      bytes += w.length;
    }
    return (bytes - 44 * _ready.length) / 2 / rate;
  }

  /// Where a sentence rests. The narrator needs the same answer to know
  /// where the highlight should wait, so it lives in core.
  static List<Clause> clauses(String text) => splitClauses(text);

  Future<Uint8List?> _synth(String text) async {
    final session = _session;
    final config = _config;
    if (session == null || config == null) return null;

    final parts = clauses(text);
    if (parts.isEmpty) return null;

    final pieces = <Float32List>[];
    for (final (clause, rest) in parts) {
      // Ask espeak for the accent this voice was TRAINED on. A voice
      // trained on Received Pronunciation, fed General American phonemes,
      // says the right words in a subtly wrong mouth.
      final phonemes =
          await phonemizer.phonemize(clause, lang: _accent(config));
      // length_scale is duration: larger is slower, so the reader's rate
      // has to be inverted into it.
      final audio = await session.run(phonemes,
          lengthScale: config.lengthScale / _rate, speaker: speaker);
      if (audio.isEmpty) continue;
      pieces.add(audio);
      // the rest itself, shortened when the reader is reading faster
      if (rest > 0 && parts.length > 1) {
        final n = (config.sampleRate * rest / _rate).round();
        if (n > 0) pieces.add(Float32List(n));
      }
    }
    if (pieces.isEmpty) return null;

    var total = 0;
    for (final p in pieces) {
      total += p.length;
    }
    final joined = Float32List(total);
    var at = 0;
    for (final p in pieces) {
      joined.setAll(at, p);
      at += p.length;
    }
    return encodeWav(joined, config.sampleRate);
  }

  /// True while a fill is running, so they cannot pile up on each other.
  bool _filling = false;

  /// Build a lead while the reader listens to the lead already built.
  Future<void> _fillAhead() async {
    if (_filling) return;
    _filling = true;
    try {
      for (final raw in _upcoming) {
        if (_readySeconds >= readyAheadSeconds) break;
        if (_ready.length >= readyAheadMost) break;
        final text = raw.trim();
        if (text.isEmpty || _ready.containsKey(text)) continue;
        if (!_making.add(text)) continue;
        try {
          final wav = await _synth(text);
          if (wav != null && !_stopping) _ready[text] = wav;
        } catch (_) {
          // a sentence that will not synthesise is left to fail when it is
          // reached, rather than taking the queue down with it
        } finally {
          _making.remove(text);
        }
      }
    } finally {
      _filling = false;
    }
  }

  /// The accent this voice asks for, in its own words.
  ///
  /// Handed on as-is: [espeakVoiceFor] is the one place that knows how to
  /// turn a voice's idea of "en-us" into espeak's idea of it. Mapping it
  /// here as well is how the accent came to be worked out and then thrown
  /// away, leaving every voice speaking British English.
  String _accent(PiperVoiceConfig config) {
    final named = config.espeakVoice.trim();
    return named.isEmpty ? languageOf(voice.languageCode) : named;
  }

  @override
  Future<void> stop() async {
    _stopping = true;
    await sink.stop();
  }

  @override
  /// Piper hands back one block of audio per sentence with no word timing,
  /// so it reports no ranges and the narrator sweeps instead.
  @override
  void onRange(void Function(int start, int end) cb) {}
  @override
  void onStarted(void Function() cb) => _started = cb;

  /// Piper renders far faster than it speaks, so there is nothing to
  /// prepare and nothing to offer the reader.
  @override
  bool get isSlow => false;

  /// How long the audio now playing lasts, read off the WAV itself.
  Duration? _playing;

  @override
  Duration? get currentDuration => _playing;

  /// 16-bit mono after a 44-byte header.
  Duration _lengthOf(Uint8List wav, int sampleRate) => Duration(
      microseconds:
          ((wav.length - 44) / 2 / sampleRate * 1000000).round().clamp(0, 1 << 40));

  @override
  void cancelPrepare() {
    // what was being made for a place the reader has left is waste, and it
    // is in front of what they asked for
    _upcoming = const [];
  }

  @override
  Future<bool> holdAudio() => sink.hold();

  @override
  Future<bool> resumeAudio() => sink.resume();

  @override
  void onDone(void Function() cb) => _done = cb;
  @override
  void onError(void Function(String message) cb) => _error = cb;

  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {
    _upcoming = upcoming;
    await _fillAhead();
    onProgress?.call(upcoming.length, upcoming.length);
  }

  @override
  Future<void> dispose() async {
    _stopping = true;
    try {
      await sink.stop();
    } catch (_) {}
    try {
      await _session?.close();
    } catch (_) {}
    _session = null;
    try {
      await sink.dispose();
    } catch (_) {}
  }
}

/// Somewhere to keep synthesised audio for the player.
Directory voiceScratchDir(Directory root) =>
    Directory('${root.path}${Platform.pathSeparator}voice-scratch');
