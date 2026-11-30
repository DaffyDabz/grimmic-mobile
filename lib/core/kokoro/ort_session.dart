/// Running kokoro-v1.0.onnx on the device.
///
/// The model's contract, read off the file itself rather than from
/// documentation:
///   tokens  int64   [1, sequence]   padded with a 0 at each end
///   style   float32 [1, 256]        the voice row for this token count
///   speed   float32 [1]
///   audio   float32 [samples]       24 kHz mono
///
/// CPU only, deliberately. The graph is six LSTMs, six ConvTransposes,
/// eighty-eight 1-D convolutions and dynamic shapes; NNAPI, CoreML and
/// XNNPACK all reject LSTM and are 2-D-convolution oriented, so every one of
/// them would split the graph into fragments and run it slower than plain
/// CPU while adding a large surface for device-specific failure.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'kokoro_tts.dart';

class OrtKokoroSession implements KokoroSession {
  OrtKokoroSession(this.modelPath, {this.threads});

  /// A real file on disk — the runtime cannot read a Flutter asset.
  final String modelPath;

  /// How many cores to spread each operator across. Null lets the runtime
  /// decide, which on a phone tends to mean far fewer than are available.
  final int? threads;

  OrtSession? _session;
  String? _tokensInput;
  String? _styleInput;
  String? _speedInput;
  String? _audioOutput;

  bool get isLoaded => _session != null;

  @override
  Future<void> load() async {
    if (_session != null) return;
    // Big cores only. A phone's little cores are slower than the
    // synchronisation costs of using them, and spreading a latency-bound
    // graph across every core tends to make it slower, not faster.
    final cores = threads ?? _defaultThreads();
    final session = await OnnxRuntime().createSession(
      modelPath,
      options: OrtSessionOptions(
        intraOpNumThreads: cores,
        interOpNumThreads: 1,
        providers: const [OrtProvider.CPU],
      ),
    );
    _session = session;

    // Bind by name rather than by position. Two exports of this model are
    // in circulation — an older one calling the first input `tokens` and a
    // newer one calling it `input_ids` — and getting it wrong produces a
    // runtime error a long way from the cause.
    String pick(List<String> names, List<String> wanted, String what) {
      for (final w in wanted) {
        if (names.contains(w)) return w;
      }
      throw KokoroModelException(
          'this model has no $what input (it has: ${names.join(', ')})');
    }

    _tokensInput = pick(session.inputNames, ['tokens', 'input_ids'], 'tokens');
    _styleInput = pick(session.inputNames, ['style', 'ref_s'], 'style');
    _speedInput = pick(session.inputNames, ['speed'], 'speed');
    _audioOutput = session.outputNames.isEmpty
        ? throw const KokoroModelException('this model produces no output')
        : (session.outputNames.contains('audio')
            ? 'audio'
            : session.outputNames.first);

    // One throwaway run. ONNX Runtime lays out its arenas and picks its
    // kernels on the FIRST inference, not when the session opens, and that
    // cost would otherwise land on the sentence the reader taps first.
    try {
      await run(const [0, 16, 0], Float32List(256), 1.0);
    } catch (_) {
      // a warm-up that fails tells us nothing the first sentence will not
    }
  }

  @override
  Future<Float32List> run(
      List<int> tokens, Float32List style, double speed) async {
    final session = _session;
    if (session == null) {
      throw const KokoroModelException('the model was not loaded');
    }

    final tokenValue = await OrtValue.fromList(
        Int64List.fromList(tokens), [1, tokens.length]);
    final styleValue = await OrtValue.fromList(style, [1, style.length]);
    final speedValue =
        await OrtValue.fromList(Float32List.fromList([speed]), [1]);

    Map<String, OrtValue>? out;
    try {
      out = await session.run({
        _tokensInput!: tokenValue,
        _styleInput!: styleValue,
        _speedInput!: speedValue,
      });
      final audio = out[_audioOutput!];
      if (audio == null) {
        throw const KokoroModelException('the model returned no audio');
      }
      final flat = await audio.asFlattenedList();
      return Float32List.fromList(
          flat.map((v) => (v as num).toDouble()).toList());
    } finally {
      // The native side holds all of these until they are let go — the
      // OUTPUT included. A book is tens of thousands of sentences, and a
      // few seconds of audio left behind on each one is the whole heap.
      await tokenValue.dispose();
      await styleValue.dispose();
      await speedValue.dispose();
      for (final v in out?.values ?? const <OrtValue>[]) {
        try {
          await v.dispose();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> close() async {
    await _session?.close();
    _session = null;
  }
}

/// A sensible number of worker threads for this device.
int _defaultThreads() {
  final cores = Platform.numberOfProcessors;
  if (cores <= 2) return cores;
  // half the cores, capped: phones report every core including the small
  // ones, and piling every thread on makes this graph slower
  return (cores ~/ 2).clamp(2, 4);
}

class KokoroModelException implements Exception {
  const KokoroModelException(this.message);
  final String message;
  @override
  String toString() => message;
}
