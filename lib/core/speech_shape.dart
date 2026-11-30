/// How a sentence is spread over the time it takes to say.
///
/// The highlight used to walk a sentence at a constant characters-a-second,
/// which is true only of a sentence read without rests. Once a real pause
/// is put at every comma, the same sentence takes longer without gaining
/// any characters — and a sentence of three clauses holds far more silence
/// than one of none, so no single rate fits both. The mark tells us where
/// the voice waits, so the highlight can wait there too.
library;

/// How long to rest on each mark, in seconds at normal speed.
const Map<String, double> restAfterMark = {
  ',': 0.22,
  ';': 0.34,
  ':': 0.34,
  '—': 0.30,
  '–': 0.30,
  '-': 0.12,
  ')': 0.16,
};

/// A clause and the rest that follows it.
typedef Clause = (String text, double rest);

/// Split at the marks, keeping each mark with the clause it closes.
List<Clause> splitClauses(String text) {
  final out = <Clause>[];
  final buf = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    buf.write(ch);
    final rest = restAfterMark[ch];
    if (rest != null) {
      final part = buf.toString().trim();
      if (part.isNotEmpty) out.add((part, rest));
      buf.clear();
    }
  }
  final tail = buf.toString().trim();
  if (tail.isNotEmpty) out.add((tail, 0));
  // a clause of nothing but punctuation has nothing to say, and costs a
  // whole run through the model to say it
  return out
      .where((c) => c.$1.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').isNotEmpty)
      .toList();
}

/// Where the voice has got to, as a fraction of a sentence's characters,
/// after a given fraction of its time.
class SpeechShape {
  const SpeechShape(this._marks, this.seconds);

  /// (time so far / total, characters so far / total), at every clause
  /// boundary and every end of rest.
  final List<(double, double)> _marks;

  /// How long the whole sentence takes, at the rate it was built with.
  final double seconds;

  /// The shape of [speak] read at [charsPerSecond], with rests scaled by
  /// the reading speed the way the engine scales them.
  factory SpeechShape.of(String speak, double charsPerSecond,
      {double rate = 1.0}) {
    final clauses = splitClauses(speak);
    // The clauses are trimmed, so their characters do not add up to the
    // sentence's — count what is actually spoken, or the highlight stops a
    // word short of the full stop.
    var chars = 0;
    for (final (text, _) in clauses) {
      chars += text.length;
    }
    if (clauses.length < 2 || chars == 0 || charsPerSecond <= 0) {
      // nothing to wait for: the old straight line is exactly right
      return SpeechShape(const [(0, 0), (1, 1)],
          chars == 0 || charsPerSecond <= 0 ? 0 : chars / charsPerSecond);
    }

    var speaking = 0.0;
    var resting = 0.0;
    for (final (text, rest) in clauses) {
      speaking += text.length / charsPerSecond;
      resting += rest / (rate <= 0 ? 1 : rate);
    }
    final total = speaking + resting;
    if (total <= 0) return SpeechShape(const [(0, 0), (1, 1)], 0);

    final marks = <(double, double)>[(0, 0)];
    var t = 0.0;
    var c = 0;
    for (final (text, rest) in clauses) {
      // the clause itself: characters advance with time
      t += text.length / charsPerSecond;
      c += text.length;
      marks.add((t / total, c / chars));
      // the rest: time passes, the highlight stays where it is
      if (rest > 0) {
        t += rest / (rate <= 0 ? 1 : rate);
        marks.add((t / total, c / chars));
      }
    }
    marks.add((1, 1));
    return SpeechShape(marks, total);
  }

  /// The fraction of the sentence's characters spoken by [timeFraction].
  double charsAt(double timeFraction) {
    final at = timeFraction.clamp(0.0, 1.0);
    for (var i = 1; i < _marks.length; i++) {
      final (t1, c1) = _marks[i];
      if (at > t1) continue;
      final (t0, c0) = _marks[i - 1];
      final span = t1 - t0;
      if (span <= 0) return c1;
      return c0 + (c1 - c0) * ((at - t0) / span);
    }
    return 1;
  }
}
