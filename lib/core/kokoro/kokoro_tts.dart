/// The Kokoro voice as a [TtsEngine], so Mimic mode cannot tell it apart
/// from the system narrator.
///
/// The three native pieces — phonemizer, neural network, audio out — are
/// behind interfaces. That keeps this file testable without a device, and
/// means swapping the runtime later touches one class, not the reader.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../narrator.dart';
import '../wav.dart';
import 'audio_shape.dart';
import 'tokenizer.dart';
import 'voice_bank.dart';

/// Text in, espeak-ng style IPA phonemes out. Kokoro is unusable without a
/// faithful one — its quality collapses on wrong phonemes.
abstract class Phonemizer {
  Future<void> load();

  /// [lang] is 'en-gb' for the b* voices, 'en-us' for the a* ones.
  Future<String> phonemize(String text, {String lang});
}

/// Runs kokoro-v1.0.onnx: tokens + style + speed -> 24 kHz float32 mono.
abstract class KokoroSession {
  Future<void> load();
  Future<Float32List> run(List<int> tokens, Float32List style, double speed);
  Future<void> close();
}

/// Somewhere to send finished audio.
abstract class AudioSink {
  /// Play [wav] to the end. Completes when it finishes, or early if stopped.
  Future<void> play(Uint8List wav);
  Future<void> stop();
  Future<void> setVolume(double volume);

  /// Hold the current audio where it is. False if this sink cannot.
  Future<bool> hold();

  /// Carry on from where [hold] stopped. False if it could not.
  Future<bool> resume();

  /// Let go of the platform player. It holds a native decoder until told.
  Future<void> dispose();
}

/// Kokoro speaks at 24 kHz.
const int kokoroSampleRate = 24000;

class KokoroTts implements TtsEngine {
  KokoroTts({
    required this.phonemizer,
    required this.session,
    required this.vocab,
    required this.voice,
    required this.sink,
    this.lang = 'en-gb',
    this.sweepInterval = const Duration(milliseconds: 60),
  });

  final Phonemizer phonemizer;
  final KokoroSession session;
  final PhonemeVocab vocab;
  final VoiceBank voice;
  final AudioSink sink;

  /// bm_lewis is British, so en-gb — the same choice engine.py makes.
  final String lang;

  /// How often the word highlight steps forward.
  final Duration sweepInterval;

  double _rate = 1.0;
  void Function()? _done;
  void Function(String)? _error;

  Timer? _sweep;
  bool _stopping = false;
  void Function()? _started;

  /// Where sentences already synthesised are kept, ON DISK.
  ///
  /// This model takes several seconds of work per second of speech, so
  /// rendering only when asked leaves a long silence before every sentence.
  /// A whole chapter of audio is far too much to hold in memory — a
  /// half-hour chapter is some eighty megabytes of it — so what has been
  /// rendered is written out and played from there. It also survives the app
  /// being closed, which is the difference between preparing a chapter once
  /// and preparing it every time.
  Directory? cacheDir;

  /// One render at a time. There is a single native session, and two calls
  /// into it at once contend for it and finish later than they would in
  /// turn. Because each queued render is only enqueued once the one before
  /// it has finished, a sentence wanted for playing slots in after at most
  /// one other — a chapter render does not lock the reader out.
  Future<void> _lane = Future<void>.value();

  /// Bumped to call off a chapter render. Deliberately NOT touched by
  /// [stop]: pausing the reading should not throw away work in progress.
  int _prepareEpoch = 0;

  /// How long the audio now playing lasts, read off the WAV itself.
  Duration? _playing;

  @override
  Duration? get currentDuration => _playing;

  /// 16-bit mono after a 44-byte header.
  Duration _lengthOf(Uint8List wav, int sampleRate) => Duration(
      microseconds: ((wav.length - 44) / 2 / sampleRate * 1000000)
          .round()
          .clamp(0, 1 << 40));

  /// Stop rendering ahead. Whatever is already on disk stays there.
  @override
  void cancelPrepare() => _prepareEpoch++;

  @override
  bool get isSlow => true;

  /// Where [text] rendered at [rate] lives.
  ///
  /// The rate is passed in rather than read from the field: the render is
  /// asynchronous, and a reader who moves the speed slider while a chapter
  /// is rendering would otherwise get audio at the new speed filed under the
  /// old speed's name, and hear it for ever after.
  File? _cacheFile(String text, double rate) {
    final dir = cacheDir;
    if (dir == null) return null;
    final key = sha1
        .convert(utf8.encode('$lang|${rate.toStringAsFixed(2)}|$text'))
        .toString();
    return File('${dir.path}${Platform.pathSeparator}$key.wav');
  }

  /// Set when a phrase could not be synthesised, so callers can fall back.
  String lastError = '';

  @override
  Future<void> init() async {
    await phonemizer.load();
    await session.load();
  }

  @override
  Future<List<String>> voices() async => const ['bm_lewis'];

  @override
  Future<void> configure({String? voice, double? rate, double? volume}) async {
    // one voice ships, so `voice` is accepted and ignored rather than failing
    if (rate != null) _rate = rate.clamp(0.5, 2.0);
    if (volume != null) await sink.setVolume(volume.clamp(0.0, 1.0));
  }

  /// Which utterance is the current one. See the note in PiperTts: a tap
  /// during synthesis cleared the flag the previous call was about to
  /// check, and both went on to play.
  int _gen = 0;

  @override
  Future<void> speak(String text) async {
    final gen = ++_gen;
    _stopping = false;
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      _done?.call();
      return;
    }
    final rate = _rate;
    try {
      final wav =
          await _fromCache(trimmed, rate) ?? await _renderInTurn(trimmed, rate);
      if (_stopping || gen != _gen) return;
      if (wav == null || wav.isEmpty) {
        // nothing sayable — a row of dashes, say. Move on rather than hang.
        _done?.call();
        return;
      }
      _playing = _lengthOf(wav, kokoroSampleRate);
      _started?.call();
      await sink.play(wav);
    } catch (e) {
      lastError = '$e';
      _stopSweep();
      _error?.call('$e');
      return;
    }
    if (gen != _gen) return;
    _stopSweep();
    // No range is reported here. An end-of-sentence range looks to the
    // narrator exactly like a voice that tracks words, which switches its
    // own sweep off for good — so the follow-the-words highlight moved for
    // the first sentence and then never again.
    if (!_stopping) _done?.call();
  }

  /// Already rendered earlier, or in an earlier session?
  Future<Uint8List?> _fromCache(String text, double rate) async {
    final file = _cacheFile(text, rate);
    if (file == null ||
        !file.existsSync() ||
        file.lengthSync() <= _wavHeaderBytes) {
      return null;
    }
    try {
      return file.readAsBytesSync();
    } catch (_) {
      return null;
    }
  }

  /// Renders queued or running, by the text they are making.
  final Map<String, Future<Uint8List?>> _inFlight = {};

  /// Synthesise one sentence, waiting for the session to be free.
  ///
  /// Asking twice for the same sentence joins the first request rather than
  /// making it twice. This matters: a chapter render and the reading walk
  /// the same sentences in the same order, so without it the reader's next
  /// sentence gets rendered a second time while the first copy is still in
  /// the oven, and the chapter takes twice as long for no gain.
  Future<Uint8List?> _renderInTurn(String text, double rate) {
    final key = '${rate.toStringAsFixed(2)}|$text';
    final running = _inFlight[key];
    if (running != null) return running;

    final done = Completer<Uint8List?>();
    _inFlight[key] = done.future;
    _lane = _lane.then((_) async {
      try {
        done.complete(await _render(text, atRate: rate));
      } catch (e, s) {
        done.completeError(e, s);
      }
    });
    // clear the slot however it ended, and swallow the error here so a
    // failure reaches the caller and not the zone
    done.future
        .whenComplete(() => _inFlight.remove(key))
        .catchError((_) => null);
    return done.future;
  }

  /// Synthesise one sentence to playable audio.
  ///
  /// A long sentence goes through the model in pieces. The voice bank has
  /// one style row per token count and stops at 510, so anything longer has
  /// nowhere to look; clipping it, which is what the tokenizer does on its
  /// own, silently loses the end of the sentence — the book reads with
  /// words missing and nothing says so.
  Future<Uint8List?> _render(String text, {double? atRate}) async {
    final rate = atRate ?? _rate;
    final phonemes =
        vocab.keepKnown(await phonemizer.phonemize(text, lang: lang));
    if (phonemes.isEmpty) return null;

    final pieces = <Float32List>[];
    for (final part in splitPhonemes(phonemes)) {
      final tokens = vocab.tokenize(part);
      if (tokens.isEmpty) continue;
      final input = KokoroInput.forTokens(tokens);
      final samples =
          await session.run(input.tokens, voice.styleFor(input.styleRow), rate);
      if (samples.isEmpty) continue;
      // Trim each piece, not just the whole: the model leaves close to half
      // a second of near-silence at each end of everything it makes, and
      // between two pieces of one sentence that would be an audible seam.
      pieces.add(trimSilence(samples, kokoroSampleRate));
    }
    if (pieces.isEmpty) return null;
    return encodeWav(_join(pieces), kokoroSampleRate);
  }

  static Float32List _join(List<Float32List> pieces) {
    if (pieces.length == 1) return pieces.first;
    var total = 0;
    for (final p in pieces) {
      total += p.length;
    }
    final out = Float32List(total);
    var at = 0;
    for (final p in pieces) {
      out.setAll(at, p);
      at += p.length;
    }
    return out;
  }

  @override
  Future<void> prepare(List<String> upcoming,
      {void Function(int done, int total)? onProgress}) async {
    final dir = cacheDir;
    if (dir == null) return;
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final epoch = _prepareEpoch;
    var done = 0;
    for (final raw in upcoming) {
      if (_prepareEpoch != epoch) return;
      final text = raw.trim();
      // read once, so the name and the audio cannot disagree
      final rate = _rate;
      final file = text.isEmpty ? null : _cacheFile(text, rate);
      if (file != null &&
          !(file.existsSync() && file.lengthSync() > _wavHeaderBytes)) {
        try {
          final wav = await _renderInTurn(text, rate);
          if (wav != null && wav.isNotEmpty) {
            // write beside and rename, so a half-written file is never
            // mistaken for a rendered sentence
            final tmp = File('${file.path}.part');
            tmp.writeAsBytesSync(wav, flush: true);
            tmp.renameSync(file.path);
          }
        } catch (_) {
          // a sentence that will not render is left to fail when it is
          // reached, rather than taking the whole chapter down with it
        }
      }
      onProgress?.call(++done, upcoming.length);
    }
  }

  /// A WAV shorter than its own header is a failed write, not audio.
  static const int _wavHeaderBytes = 44;

  /// How much rendered audio is sitting on disk.
  int get cachedBytes {
    final dir = cacheDir;
    if (dir == null || !dir.existsSync()) return 0;
    var total = 0;
    for (final f in dir.listSync().whereType<File>()) {
      try {
        total += f.lengthSync();
      } catch (_) {}
    }
    return total;
  }

  /// Throw away rendered audio — it is only ever a cache.
  void clearCache() {
    cancelPrepare();
    final dir = cacheDir;
    if (dir == null || !dir.existsSync()) return;
    for (final f in dir.listSync().whereType<File>()) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }

  @override
  void onStarted(void Function() cb) => _started = cb;

  @override
  Future<bool> holdAudio() => sink.hold();

  @override
  Future<bool> resumeAudio() => sink.resume();

  @override
  Future<void> dispose() async {
    cancelPrepare();
    _stopping = true;
    _stopSweep();
    try {
      await sink.stop();
    } catch (_) {}
    // let a render already inside the model finish rather than closing the
    // session under it, which crashes in native code
    try {
      await _lane;
    } catch (_) {}
    try {
      await session.close();
    } catch (_) {}
    try {
      await sink.dispose();
    } catch (_) {}
  }

  void _stopSweep() {
    _sweep?.cancel();
    _sweep = null;
  }

  @override
  Future<void> stop() async {
    _stopping = true;
    _stopSweep();
    await sink.stop();
  }

  /// This voice cannot say where in a sentence it has got to — the model
  /// hands back one block of audio. The narrator's own sweep does the
  /// following, and is told so by the absence of any range from here.
  @override
  void onRange(void Function(int start, int end) cb) {}

  @override
  void onDone(void Function() cb) => _done = cb;

  @override
  void onError(void Function(String message) cb) => _error = cb;
}

/// Character spans of the words in [text], in order.
List<(int, int)> wordSpans(String text) {
  final out = <(int, int)>[];
  var i = 0;
  while (i < text.length) {
    while (i < text.length && _isSpace(text[i])) {
      i++;
    }
    if (i >= text.length) break;
    final start = i;
    while (i < text.length && !_isSpace(text[i])) {
      i++;
    }
    out.add((start, i));
  }
  return out;
}

bool _isSpace(String c) => c == ' ' || c == '\n' || c == '\t' || c == '\r';

/// The word that should be lit when [fraction] of the audio has played.
/// Null once the sentence is finished, so the caller can stop sweeping.
(int, int)? wordAtFraction(
    List<(int, int)> words, int textLength, double fraction) {
  if (words.isEmpty) return null;
  if (fraction >= 1.0) return null;
  if (fraction <= 0) return words.first;
  // Position by CHARACTER, not by word index: a long word takes longer to
  // say than a short one, and stepping per word drifts badly on real prose.
  final target = fraction * textLength;
  for (final w in words) {
    if (target < w.$2) return w;
  }
  return words.last;
}
