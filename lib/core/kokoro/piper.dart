/// Piper: a second neural voice, chosen because it runs.
///
/// Kokoro measured 3.7x slower than real time on a 2019 tablet — correct
/// audio, uselessly slow — and fp16 only reached 3.1x. Piper is built for
/// weak hardware and, importantly, is fed by the SAME espeak phonemes, so
/// the hard half of the work carries straight over.
///
/// Its tokenizing is not Kokoro's. Each phoneme maps to a LIST of ids, a
/// pad is inserted between every phoneme, and the sequence is wrapped in
/// beginning- and end-of-sentence markers. Getting any of that wrong
/// produces audio that sounds like speech and is not the words you asked
/// for, which is worse than silence.
library;

import 'dart:convert';
import 'dart:typed_data';

/// A Piper voice's own description of itself, from the .onnx.json beside it.
class PiperVoiceConfig {
  const PiperVoiceConfig({
    required this.sampleRate,
    required this.espeakVoice,
    required this.phonemeIds,
    required this.noiseScale,
    required this.lengthScale,
    required this.noiseW,
    this.speakers = 1,
  });

  final int sampleRate;

  /// espeak's own name for the accent this voice was trained on. Use it:
  /// a voice trained on Received Pronunciation fed General American
  /// phonemes says the right words in a subtly wrong mouth.
  final String espeakVoice;

  /// phoneme character -> the ids it becomes. One character can map to
  /// several ids, which is why this is a list.
  final Map<String, List<int>> phonemeIds;

  final double noiseScale;
  final double lengthScale;
  final double noiseW;

  /// How many voices live in this one model. Several of the best Piper
  /// voices are multi-speaker — libritts_r carries nine hundred narrators
  /// trained on read audiobooks in a single file — and they take a speaker
  /// id as an extra input. Without one the model refuses to run at all,
  /// which is why they could not be used before.
  final int speakers;

  bool get hasManyVoices => speakers > 1;

  static PiperVoiceConfig fromJson(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    final audio = (j['audio'] ?? const {}) as Map<String, dynamic>;
    final inference =
        (j['inference'] ?? const {}) as Map<String, dynamic>;
    final espeak = (j['espeak'] ?? const {}) as Map<String, dynamic>;
    final raw = (j['phoneme_id_map'] ?? const {}) as Map<String, dynamic>;

    return PiperVoiceConfig(
      sampleRate: (audio['sample_rate'] as num?)?.toInt() ?? 22050,
      espeakVoice: '${espeak['voice'] ?? 'en-gb'}',
      phonemeIds: {
        for (final e in raw.entries)
          e.key: (e.value as List).map((v) => (v as num).toInt()).toList(),
      },
      noiseScale: (inference['noise_scale'] as num?)?.toDouble() ?? 0.667,
      lengthScale: (inference['length_scale'] as num?)?.toDouble() ?? 1.0,
      noiseW: (inference['noise_w'] as num?)?.toDouble() ?? 0.8,
      speakers: (j['num_speakers'] as num?)?.toInt() ?? 1,
    );
  }

  int get pad => phonemeIds['_']?.first ?? 0;
  int get bos => phonemeIds['^']?.first ?? 1;
  int get eos => phonemeIds[r'$']?.first ?? 2;

  /// Ids for a phoneme string, in Piper's own arrangement:
  /// start marker, then every phoneme separated by a pad, then the end
  /// marker. Phonemes the voice has no id for are dropped rather than
  /// guessed at.
  List<int> tokenize(String phonemes) {
    final out = <int>[bos, pad];
    for (final rune in phonemes.runes) {
      final ids = phonemeIds[String.fromCharCode(rune)];
      if (ids == null) continue;
      out.addAll(ids);
      out.add(pad);
    }
    out.add(eos);
    return out;
  }

  /// The three knobs the model takes as one tensor, in this order.
  Float32List get scales =>
      Float32List.fromList([noiseScale, lengthScale, noiseW]);
}
