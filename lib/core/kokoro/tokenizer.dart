/// Turning espeak-ng phonemes into the token ids the Kokoro model was
/// trained on. This is a faithful port of kokoro_onnx's Tokenizer.tokenize:
/// map each CHARACTER of the phoneme string through the vocab, dropping
/// anything the model has no token for.
library;

import 'dart:convert';

/// The model's context length. The voice bank has one style row per possible
/// token count, so a longer phrase than this has nowhere to look.
const int maxPhonemeLength = 510;

class PhonemeVocab {
  const PhonemeVocab(this.table);

  /// phoneme character -> token id
  final Map<String, int> table;

  factory PhonemeVocab.fromJson(String source) {
    final raw = jsonDecode(source) as Map<String, dynamic>;
    return PhonemeVocab(raw.map((k, v) => MapEntry(k, (v as num).toInt())));
  }

  int get size => table.length;

  /// Token ids for [phonemes]. Characters with no token are dropped, exactly
  /// as the Python does — the model simply has no symbol for them.
  List<int> tokenize(String phonemes) {
    final clipped = _clip(phonemes);
    final out = <int>[];
    for (final rune in clipped.runes) {
      final id = table[String.fromCharCode(rune)];
      if (id != null) out.add(id);
    }
    return out;
  }

  /// Drop characters the model cannot represent. The Python does this inside
  /// phonemize(); doing it here as well is harmless and keeps the two steps
  /// independently testable.
  String keepKnown(String phonemes) {
    final b = StringBuffer();
    for (final rune in phonemes.runes) {
      final ch = String.fromCharCode(rune);
      if (table.containsKey(ch)) b.write(ch);
    }
    return b.toString().trim();
  }

  /// Python slices the phoneme STRING before tokenising, so a long sentence
  /// loses its tail rather than being rejected.
  static String _clip(String phonemes) => phonemes.length > maxPhonemeLength
      ? phonemes.substring(0, maxPhonemeLength)
      : phonemes;
}

/// The full model input: padded tokens plus the style row to use.
class KokoroInput {
  const KokoroInput(this.tokens, this.styleRow);

  /// The model wants a leading and trailing pad token.
  final List<int> tokens;

  /// Which row of the voice bank this phrase uses — the UNPADDED token count.
  final int styleRow;

  static KokoroInput forTokens(List<int> tokens) =>
      KokoroInput([0, ...tokens, 0], tokens.length);
}
