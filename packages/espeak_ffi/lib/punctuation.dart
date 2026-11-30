/// Putting the punctuation back.
///
/// espeak's own text-to-phonemes throws punctuation away: it is telling you
/// how to SAY the words, and a comma is not a sound. But Kokoro was trained
/// on phoneme strings that keep it, and those marks are most of what gives
/// the voice its pauses and its shape — without them the reading runs on
/// flatly with no breath in it.
///
/// The Python side handles this by splitting the text at every mark,
/// phonemizing the pieces separately, and reassembling with the marks back
/// in place. Splitting genuinely changes the result and has to be done the
/// same way: "p.m." phonemized whole comes out as one run, but split at the
/// stops it becomes "pˈiː.ˈɛm." — which is what the model was trained on.
///
/// This file is a port of GPLv3 logic and lives in this package for the
/// same reason espeak-ng does: so both can be removed together.
library;

/// The marks the Python side preserves by default.
const String defaultMarks = r';:,.!?¡¿—…"«»“”';

final RegExp _markPattern = RegExp('[${RegExp.escape(defaultMarks)}]');

/// One piece of the split: either text to phonemize, or a mark to keep.
class _Piece {
  const _Piece(this.text, this.isMark, this.spaceBefore);
  final String text;
  final bool isMark;

  /// Was there whitespace before this piece in the original? The space
  /// belongs to the ORIGINAL text, not to the phonemes, so it has to be
  /// carried across rather than guessed at reassembly.
  final bool spaceBefore;
}

List<_Piece> _split(String text) {
  final pieces = <_Piece>[];
  var buffer = StringBuffer();
  var pendingSpace = false;
  var bufferHadSpace = false;

  void flushText() {
    final s = buffer.toString().trim();
    if (s.isNotEmpty) pieces.add(_Piece(s, false, bufferHadSpace));
    buffer = StringBuffer();
    bufferHadSpace = false;
  }

  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    if (_markPattern.hasMatch(ch)) {
      flushText();
      pieces.add(_Piece(ch, true, pendingSpace));
      pendingSpace = false;
      continue;
    }
    if (ch.trim().isEmpty) {
      if (buffer.isEmpty) {
        pendingSpace = true;
      } else {
        buffer.write(ch);
      }
      continue;
    }
    if (buffer.isEmpty) {
      bufferHadSpace = pendingSpace;
      pendingSpace = false;
    }
    buffer.write(ch);
  }
  flushText();
  return pieces;
}

/// Phonemize [text] with its punctuation kept.
///
/// [phonemizeChunk] is given a piece of plain text with no marks in it and
/// must return its phonemes.
String phonemizePreservingPunctuation(
    String text, String Function(String) phonemizeChunk) {
  if (text.trim().isEmpty) return '';
  final pieces = _split(text);
  final out = StringBuffer();

  for (final piece in pieces) {
    if (piece.spaceBefore && out.isNotEmpty) out.write(' ');
    if (piece.isMark) {
      out.write(piece.text);
    } else {
      out.write(phonemizeChunk(piece.text).trim());
    }
  }
  return out.toString().trim();
}
