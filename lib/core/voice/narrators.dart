/// Which of a multi-speaker voice's narrators are male and which female.
///
/// LibriTTS publishes no speaker metadata anywhere reachable, so the voices
/// were MEASURED: the same line synthesised in all nine hundred and four,
/// and the median pitch of the voiced frames taken. Adult male speech sits
/// around 85-155 Hz and adult female around 165-255 Hz, so they separate
/// cleanly, with a band left in the middle for the ones that do not.
///
/// A hundred and eight are left unsure rather than guessed at. Being told
/// "probably" is worse than being told nothing, when the answer is one tap
/// of Hear this one away.
library;

import 'package:flutter/services.dart' show rootBundle;

enum NarratorKind { male, female, unsure }

class Narrators {
  const Narrators(this.labels);

  /// One character per speaker id: M, F or ?.
  final String labels;

  static const Narrators none = Narrators('');

  int get count => labels.length;

  NarratorKind of(int speaker) {
    if (speaker < 0 || speaker >= labels.length) return NarratorKind.unsure;
    return switch (labels[speaker]) {
      'M' => NarratorKind.male,
      'F' => NarratorKind.female,
      _ => NarratorKind.unsure,
    };
  }

  /// The next speaker after [from] that [want] describes, wrapping round.
  /// Returns [from] when nothing matches, so a filter can never strand the
  /// reader on a voice they cannot move off.
  int next(int from, NarratorKind? want, {int step = 1}) {
    if (labels.isEmpty || want == null) {
      final to = from + step;
      return to < 0 ? 0 : (to >= count && count > 0 ? count - 1 : to);
    }
    for (var i = 1; i <= count; i++) {
      final at = (from + step * i) % count;
      if (of(at < 0 ? at + count : at) == want) {
        return at < 0 ? at + count : at;
      }
    }
    return from;
  }

  /// How many there are of each kind.
  int howMany(NarratorKind kind) =>
      labels.split('').where((c) => of(labels.indexOf(c)) == kind).length;
}

/// The handful of narrators the picker STARTS with, before the reader
/// pins their own.
///
/// Nine hundred numbered strangers is not a choice, it is a haystack. Six
/// are shown by name and the rest are a tap away for anyone who wants to
/// go looking.
///
/// Five of these are a SPREAD — taken across the range, three female and
/// two male — rather than an audition, because the app cannot listen.
///
/// No. 877 is the exception: it was found by ear and chosen to read with,
/// so it leads. The rest are a starting point, and anything here can be
/// swapped for something better with Pin this one.
const List<int> defaultNarratorPins = [108, 173, 348, 452, 624, 876];

/// The measured labels for a voice, or [Narrators.none] if it has none.
Future<Narrators> narratorsFor(String voiceKey) async {
  if (!voiceKey.contains('libritts_r')) return Narrators.none;
  try {
    return Narrators(
        await rootBundle.loadString('assets/tts/libritts_r-speakers.txt'));
  } catch (_) {
    return Narrators.none;
  }
}
