/// Running a Piper voice on the device.
///
/// The contract differs from Kokoro's:
///   input          int64   [1, sequence]
///   input_lengths  int64   [1]
///   scales         float32 [3]  noise, length, noise_w
///   output         float32 [1, 1, samples]
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'ort_session.dart' show KokoroModelException;
import 'piper.dart';

class PiperSession {
  PiperSession(this.modelPath, this.config, {this.threads});

  final String modelPath;
  final PiperVoiceConfig config;
  final int? threads;

  OrtSession? _session;
  String? _inputName;
  String? _lengthsName;
  String? _scalesName;
  String? _outputName;

  Future<void> load() async {
    if (_session != null) return;
    final cores = threads ?? (Platform.numberOfProcessors ~/ 2).clamp(2, 4);
    final session = await OnnxRuntime().createSession(
      modelPath,
      options: OrtSessionOptions(
        intraOpNumThreads: cores,
        interOpNumThreads: 1,
        providers: const [OrtProvider.CPU],
      ),
    );
    _session = session;

    String pick(List<String> names, List<String> wanted, String what) {
      for (final w in wanted) {
        if (names.contains(w)) return w;
      }
      throw KokoroModelException(
          'this voice has no $what input (it has: ${names.join(', ')})');
    }

    _inputName = pick(session.inputNames, ['input', 'text'], 'text');
    _lengthsName =
        pick(session.inputNames, ['input_lengths', 'text_lengths'], 'lengths');
    _scalesName = pick(session.inputNames, ['scales'], 'scales');
    // Multi-speaker models take one more input. Single-speaker ones do not
    // have it at all, so it is looked for rather than demanded.
    for (final name in const ['sid', 'speaker_id', 'speaker']) {
      if (session.inputNames.contains(name)) {
        _speakerName = name;
        break;
      }
    }
    _outputName =
        session.outputNames.isEmpty ? null : session.outputNames.first;
    if (_outputName == null) {
      throw const KokoroModelException('this voice produces no output');
    }
    await _warmUp();
  }

  /// One throwaway run, so the first real sentence does not pay for it.
  ///
  /// ONNX Runtime lays out its arenas and picks its kernels on the FIRST
  /// inference, not when the session opens. That cost lands on whichever
  /// sentence the reader taps first — the one moment they are watching and
  /// waiting. Paying it here, while the book is still opening, is free.
  Future<void> _warmUp() async {
    try {
      // two real phonemes: enough to touch every kernel, over in a moment
      await run('ə', speaker: 0);
    } catch (_) {
      // a warm-up that fails tells us nothing the first sentence will not
    }
  }

  /// The name of the speaker input, when this model has one.
  String? _speakerName;

  /// True when this model carries more than one voice.
  bool get hasSpeakers => _speakerName != null;

  /// Synthesise [phonemes], already espeak-phonemized, in the voice of
  /// [speaker] when this model carries more than one.
  Future<Float32List> run(String phonemes,
      {double? lengthScale, int speaker = 0}) async {
    final session = _session;
    if (session == null) {
      throw const KokoroModelException('the voice was not loaded');
    }
    final ids = config.tokenize(phonemes);
    if (ids.length <= 3) return Float32List(0); // nothing sayable

    // length_scale is how the reading speed is set: bigger is slower, so
    // the reader's rate has to be inverted into it.
    final scales = config.scales;
    if (lengthScale != null) scales[1] = lengthScale;

    final input =
        await OrtValue.fromList(Int64List.fromList(ids), [1, ids.length]);
    final lengths =
        await OrtValue.fromList(Int64List.fromList([ids.length]), [1]);
    final scaleValue = await OrtValue.fromList(scales, [3]);
    final sid = _speakerName == null
        ? null
        : await OrtValue.fromList(
            Int64List.fromList([speaker.clamp(0, 1 << 20)]), [1]);

    Map<String, OrtValue>? out;
    try {
      out = await session.run({
        _inputName!: input,
        _lengthsName!: lengths,
        _scalesName!: scaleValue,
        if (sid != null) _speakerName!: sid,
      });
      final audio = out[_outputName!];
      if (audio == null) {
        throw const KokoroModelException('the voice returned no audio');
      }
      final flat = await audio.asFlattenedList();
      return Float32List.fromList(
          flat.map((v) => (v as num).toDouble()).toList());
    } finally {
      // the output too: it is native memory, and one sentence's worth left
      // behind per sentence adds up to the whole book
      await sid?.dispose();
      await input.dispose();
      await lengths.dispose();
      await scaleValue.dispose();
      for (final v in out?.values ?? const <OrtValue>[]) {
        try {
          await v.dispose();
        } catch (_) {}
      }
    }
  }

  Future<void> close() async {
    await _session?.close();
    _session = null;
  }
}
