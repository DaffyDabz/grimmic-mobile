/// Shaping raw model output into something that can be played back to back.
///
/// Both of these are ports of what the desktop does. Without them the phone
/// reads the same book noticeably worse than the desktop does: stilted,
/// because every sentence carries a second of dead air, and incomplete,
/// because a long sentence loses its tail.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// Drop the near-silence the model leaves at each end, keeping [keep]
/// seconds of padding so the speech does not start abruptly.
///
/// Kokoro pads generously: on a typical sentence that is 0.43 s before the
/// first word and 0.57 s after the last. Played one after another that is a
/// second of nothing between every pair of sentences, on top of the pause
/// the reader actually asked for.
Float32List trimSilence(
  Float32List samples,
  int sampleRate, {
  double threshold = 0.004,
  double keep = 0.06,
}) {
  if (samples.isEmpty) return samples;

  var first = -1;
  var last = -1;
  for (var i = 0; i < samples.length; i++) {
    if (samples[i].abs() > threshold) {
      if (first < 0) first = i;
      last = i;
    }
  }

  final pad = (sampleRate * keep).round();
  if (first < 0) {
    // nothing above the floor anywhere: a token slice, not a whole
    // sentence's worth of silence
    return Float32List.sublistView(samples, 0, math.min(samples.length, pad));
  }
  final lo = math.max(0, first - pad);
  final hi = math.min(samples.length, last + pad);
  return Float32List.sublistView(samples, lo, hi);
}

/// The model's context length. The voice bank has one style row per token
/// count and stops here, so a longer phrase has no row to look up.
const int maxPhonemeRun = 510;

/// Break a phoneme string into runs the model can actually take.
///
/// Split at sentence-internal punctuation, then pack the pieces back
/// together into the longest runs that still fit. Splitting at punctuation
/// rather than at a fixed offset means the seam falls where the voice would
/// have paused anyway, so the joined audio does not sound cut.
List<String> splitPhonemes(String phonemes, {int limit = maxPhonemeRun}) {
  final text = phonemes.trim();
  if (text.isEmpty) return const [];
  if (text.length <= limit) return [text];

  // keep the mark with the piece it ends, the way a reader would
  final atMarks = <String>[];
  final piece = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    piece.write(ch);
    if (_marks.contains(ch)) {
      atMarks.add(piece.toString());
      piece.clear();
    }
  }
  if (piece.isNotEmpty) atMarks.add(piece.toString());

  // a single clause longer than the model takes still has to be cut, but
  // cut on a space rather than through the middle of a word
  final fitted = <String>[];
  for (final p in atMarks) {
    if (p.length <= limit) {
      fitted.add(p);
      continue;
    }
    var rest = p;
    while (rest.length > limit) {
      var cut = rest.lastIndexOf(' ', limit);
      if (cut <= 0) cut = limit;
      fitted.add(rest.substring(0, cut));
      rest = rest.substring(cut);
    }
    if (rest.isNotEmpty) fitted.add(rest);
  }

  // pack back up: fewer runs through the model is less seam and less work
  final out = <String>[];
  final run = StringBuffer();
  for (final p in fitted) {
    if (run.isNotEmpty && run.length + p.length > limit) {
      out.add(run.toString());
      run.clear();
    }
    run.write(p);
  }
  if (run.isNotEmpty) out.add(run.toString());

  return out.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
}

const _marks = {'.', ',', '!', '?', ';', ':', '—', '…'};
