/// Text normalisation and sentence segmentation, ported from the desktop's
/// reader/textproc.py so the phone reads a book exactly the way the desktop
/// does.
///
///   raw text -> blocks (paragraph/heading, junk dropped)
///            -> Sentence objects with display offsets, speak text, pauses
///
/// The character offsets produced here are the contract everything else
/// hangs off: the reading highlight, saved positions and user highlights all
/// address the document by [Sentence.start] / [Sentence.end].
library;

class Sentence {
  const Sentence({
    required this.text,
    required this.speak,
    required this.start,
    required this.end,
    required this.block,
    this.isHeading = false,
    this.pauseAfter = 0.35,
  });

  final String text; // display text, as shown in the reader
  final String speak; // normalised text handed to the narrator
  final int start; // char offset into the display document
  final int end; // char offset, exclusive
  final int block; // index of the owning block
  final bool isHeading;
  final double pauseAfter; // seconds of silence after this sentence
}

class Document {
  Document(this.display, this.sentences);

  final String display;
  final List<Sentence> sentences;

  bool get isEmpty => sentences.isEmpty;

  /// Index of the sentence containing [offset] — the last one that starts at
  /// or before it. Offsets in the gaps between sentences (blank lines) belong
  /// to the sentence before them, which is what every caller wants.
  int sentenceAt(int offset) {
    if (sentences.isEmpty) return 0;
    var lo = 0, hi = sentences.length - 1, idx = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (sentences[mid].start <= offset) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return idx;
  }
}

/// Where the book really begins: past Gutenberg's licence header, or past a
/// title page and table of contents. Returns 0 when there is nothing to skip
/// — a fresh book opens here, never anywhere later than it should.
int contentStartSentence(Document doc) {
  if (doc.sentences.length < 3) return 0;
  final display = doc.display;

  for (final marker in const [
    'START OF THE PROJECT GUTENBERG',
    'START OF THIS PROJECT GUTENBERG',
    '*** START OF',
  ]) {
    final m = display.indexOf(marker);
    if (m < 0) continue;
    final nl = display.indexOf('\n', m);
    final idx = doc.sentenceAt(nl < 0 ? m : nl) + 1;
    return idx > 0 && idx < doc.sentences.length - 1 ? idx : 0;
  }

  // A "first chapter" found past this is a misparse, so leave the book
  // alone. Proportional for a novel, with an absolute floor so that a short
  // document — where front matter is a large share of the whole — is not
  // ruled out before it starts.
  final cap = _max(display.length * 0.25, 4000);
  final heads = <int>[];
  for (var i = 0; i < doc.sentences.length; i++) {
    if (doc.sentences[i].isHeading) heads.add(i);
  }

  // A book whose very first line is its first chapter has nothing to skip.
  // Neither rule below ever answers sentence 0, so they took the SECOND
  // chapter for the start, and a child's book opened with chapter one
  // already behind it.
  if (heads.isNotEmpty && heads.first == 0) {
    final first = doc.sentences[0];
    if (_chapterHeading.hasMatch(first.text.trim())) return 0;
    final next =
        heads.length > 1 ? doc.sentences[heads[1]].start : display.length;
    final announcedLater = heads.skip(1).any((hi) =>
        doc.sentences[hi].start <= cap &&
        _chapterHeading.hasMatch(doc.sentences[hi].text.trim()));
    if (next - first.end >= 1000 && !announcedLater) return 0;
  }

  // First: a heading that actually announces a chapter.
  //
  // This is the reliable signal in a real Gutenberg epub, where the whole
  // title block — "Title :", "Author :", "Language :" — is marked up as
  // headings too, and the gap rule below therefore finds nothing and gives
  // up on the front matter entirely.
  for (final hi in heads) {
    if (doc.sentences[hi].start > cap) break;
    if (hi <= 0 || hi >= doc.sentences.length - 1) continue;
    if (_chapterHeading.hasMatch(doc.sentences[hi].text.trim())) return hi;
  }

  // Otherwise: the first heading with real body text after it. Title pages
  // and contents lists have next to none.
  for (var k = 0; k < heads.length; k++) {
    final hi = heads[k];
    if (doc.sentences[hi].start > cap) break;
    final next = k + 1 < heads.length
        ? doc.sentences[heads[k + 1]].start
        : display.length;
    if (next - doc.sentences[hi].end >= 1000 &&
        hi > 0 &&
        hi < doc.sentences.length - 1) {
      return hi;
    }
  }
  return 0;
}

double _max(double a, double b) => a > b ? a : b;

/// "Chapter I", "CHAPTER 1.", "Part One", "Book II" — and a heading that is
/// nothing but a roman numeral or a number, which is how many books label
/// their chapters.
final RegExp _chapterHeading = RegExp(
    r'^\s*(#+\s*)?((chapter|chap\.|part|book|canto)\b'
    r'|[IVXLC]{1,7}\.?\s*$'
    r'|\d{1,3}\.?\s*$)',
    caseSensitive: false);

// ---------------------------------------------------------------- constants

const double pauseSentence = 0.30;
const double pauseParagraph = 0.75;
const double pauseHeading = 1.00;

const Map<String, String> _abbrev = {
  'Mr.': 'Mister', 'Mrs.': 'Missus', 'Ms.': 'Miz', 'Dr.': 'Doctor',
  'Prof.': 'Professor', 'Jr.': 'Junior', 'Sr.': 'Senior',
  'St.': 'Saint', 'Mt.': 'Mount', 'Ft.': 'Fort',
  'vs.': 'versus', 'etc.': 'et cetera', 'e.g.': 'for example',
  'i.e.': 'that is', 'cf.': 'compare', 'approx.': 'approximately',
  'dept.': 'department', 'est.': 'established', 'min.': 'minutes',
  'max.': 'maximum', 'no.': 'number', 'No.': 'Number',
  'Gen.': 'General', 'Col.': 'Colonel', 'Capt.': 'Captain',
  'Lt.': 'Lieutenant', 'Sgt.': 'Sergeant', 'Rev.': 'Reverend',
  'Hon.': 'Honorable', 'Ave.': 'Avenue', 'Blvd.': 'Boulevard',
  'Rd.': 'Road',
};

/// Abbreviations ending in '.' that must NOT end a sentence.
final Set<String> _nonTerminal = {
  ..._abbrev.keys,
  'U.S.', 'U.K.', 'U.N.', 'Ph.D.',
  'M.D.', 'B.A.', 'M.A.', 'D.C.', 'al.',
};

final RegExp _junkLine = RegExp(
  r'^\s*('
  r'(figure|fig\.?|table|chart|diagram|illustration|plate|exhibit)\s*[\d.]+\s*[.:\-–—].*'
  r'|page\s+\d+(\s+of\s+\d+)?'
  r'|\d{1,4}'
  r'|[\d\s\-–—|.]{1,12}'
  r')\s*$',
  caseSensitive: false,
);

final RegExp _mdHeading = RegExp(r'^\s{0,3}#{1,6}\s+');
final RegExp _chapterish = RegExp(
  r'^\s*(chapter|part|book|section|prologue|epilogue|introduction|preface'
  r'|appendix|interlude|act|scene)\b[\s\dIVXLC:.\-–—]*',
  caseSensitive: false,
);

// ------------------------------------------------------------------ cleanup

String _stripMarkdown(String text) {
  var t = text;
  t = t.replaceAll(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), ''); // images
  t = t.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!); // links -> label
  t = t.replaceAllMapped(
      RegExp(r'`{1,3}([^`]*)`{1,3}'), (m) => m[1]!); // code ticks
  t = t.replaceAll(RegExp(r'^\s{0,3}>\s?', multiLine: true), '');
  t = t.replaceAll(RegExp(r'^\s{0,3}[-*+]\s+', multiLine: true), '');
  t = t.replaceAll(
      RegExp(r'^\s{0,3}(={3,}|-{3,}|\*{3,}|_{3,})\s*$', multiLine: true), '');
  t = t.replaceAllMapped(
      RegExp(r'(\*\*|__)([\s\S]+?)\1'), (m) => m[2]!); // bold
  t = t.replaceAllMapped(
      RegExp(r'(?<!\w)([*_])([^*_\n]+)\1(?!\w)'), (m) => m[2]!); // italics
  return t;
}

const Map<String, String> _pdfFixes = {
  'ﬀ': 'ff', 'ﬁ': 'fi', 'ﬂ': 'fl', 'ﬃ': 'ffi',
  'ﬄ': 'ffl', ' ': ' ', '­': '', '•': '',
  '\f': '\n\n',
};

String _fixPdfArtifacts(String text) {
  // re-join words hyphen-split across a line break: "light-\nhouse".
  // Spelled out rather than \w, which in Dart would miss any accented word.
  var t = text.replaceAllMapped(
      RegExp(r'([\p{L}\p{N}])-\n([\p{L}\p{N}])', unicode: true),
      (m) => '${m[1]}${m[2]}');
  _pdfFixes.forEach((bad, good) => t = t.replaceAll(bad, good));
  return t;
}

bool _looksLikeHeading(String raw, String joined) {
  if (_mdHeading.hasMatch(raw.trim())) return true;
  if (joined.length > 90) return false;
  if (_chapterish.hasMatch(joined) && joined.length <= 90) return true;
  // a short standalone line with no terminal punctuation reads as a title
  if (!raw.trim().contains('\n') &&
      joined.length <= 70 &&
      !RegExp(r'[.!?;:,…]$').hasMatch(joined) &&
      !joined.endsWith('"') &&
      !joined.endsWith('”') &&
      !joined.endsWith("'")) {
    return true;
  }
  if (joined == joined.toUpperCase() &&
      joined != joined.toLowerCase() &&
      joined.length <= 90) {
    return true;
  }
  return false;
}

List<(String, bool)> _toBlocks(String text) {
  var t = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  t = _fixPdfArtifacts(t);
  t = _stripMarkdown(t);

  final blocks = <(String, bool)>[];
  for (final raw in t.split(RegExp(r'\n\s*\n+'))) {
    final lines = raw
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !_junkLine.hasMatch(l))
        .toList();
    if (lines.isEmpty) continue;
    var joined = lines.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (joined.isEmpty) continue;
    final isHeading = _looksLikeHeading(raw, joined);
    if (isHeading) {
      // the '#' marks are a detection signal, not part of the title
      final stripped = joined.replaceFirst(_mdHeading, '').trim();
      if (stripped.isNotEmpty) joined = stripped;
    }
    blocks.add((joined, isHeading));
  }
  return blocks;
}

// --------------------------------------------------------------- speak text

final RegExp _numScale = RegExp(
    r'\$\s?([\d][\d,]*(?:\.\d+)?)\s*(million|billion|trillion|[kKmMbB]n?\b)?');

const Map<String, String> _scaleWords = {
  'k': 'thousand', 'm': 'million', 'mn': 'million',
  'b': 'billion', 'bn': 'billion',
  'million': 'million', 'billion': 'billion', 'trillion': 'trillion',
};

/// Turn display text into something a narrator reads naturally.
String normalizeSpeak(String text) {
  var s = text;
  const punct = {
    '‘': "'", '’': "'", '“': '"', '”': '"',
    '…': '...', '–': ' to ', '×': ' by ',
  };
  punct.forEach((bad, good) => s = s.replaceAll(bad, good));

  s = s.replaceAll(RegExp(r'\s*—\s*'), ', '); // em dash reads as a pause
  s = s.replaceAll(RegExp(r'\s+-{2,}\s+'), ', ');
  s = s.replaceAllMapped(
      RegExp(r'(\d)\s*/\s*(\d)'), (m) => '${m[1]} out of ${m[2]}');

  s = s.replaceAllMapped(_numScale, (m) {
    final amount = m[1];
    final scale = m[2];
    if (scale != null && scale.isNotEmpty) {
      final word = _scaleWords[scale.toLowerCase()] ?? scale;
      return '$amount $word dollars';
    }
    return '$amount dollars';
  });

  s = s.replaceAll('%', ' percent');
  s = s.replaceAllMapped(
      RegExp(r'(\d)\s*°\s*F\b'), (m) => '${m[1]} degrees Fahrenheit');
  s = s.replaceAllMapped(
      RegExp(r'(\d)\s*°\s*C\b'), (m) => '${m[1]} degrees Celsius');
  s = s.replaceAll(RegExp(r'\s*&\s*'), ' and ');
  s = s.replaceAll(RegExp(r'\[\d+\]'), ''); // footnote markers
  s = s.replaceAll(RegExp(r'(?<=\w)\*+'), ''); // reference asterisks

  _abbrev.forEach((abbr, full) {
    if (abbr.toLowerCase() == 'no.') {
      // only "No. 5" style, never the word "no"
      s = s.replaceAll(
          RegExp('\\b${RegExp.escape(abbr)}\\s*(?=\\d)'), '$full ');
    } else {
      s = s.replaceAll(
          RegExp('(?<![\\w.])${RegExp.escape(abbr)}(?!\\w)'), full);
    }
  });
  s = s.replaceAllMapped(RegExp(r'\b(a|p)\.m\.', caseSensitive: false),
      (m) => '${m[1]!.toUpperCase()}M');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

// ---------------------------------------------------------------- splitting

/// A sentence boundary: terminal punctuation, optional closing quotes, a gap,
/// then something that starts a new sentence.
final RegExp _sentEnd = RegExp(
    r'(?<=[.!?…])["' "'" r'”’)\]]*\s+(?=["' "'" r'“‘(\[]?[A-Z0-9])');

/// Split a paragraph into sentences, protecting known abbreviations so
/// "Mr. Baum" or "U.S." never ends one.
List<String> splitSentences(String paragraph) {
  var protected = paragraph;
  final tokens = <String, String>{};

  final abbrs = _nonTerminal.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (var i = 0; i < abbrs.length; i++) {
    final abbr = abbrs[i];
    if (protected.contains(abbr)) {
      //  + index +  cannot occur in real text
      final token = '$i';
      tokens[token] = abbr;
      protected = protected.replaceAll(abbr, token);
    }
  }
  // decimals and initials ("J. R. R. Tolkien") must not split either
  protected = protected.replaceAllMapped(
      RegExp(r'(\d)\.(\d)'), (m) => '${m[1]}${m[2]}');
  protected = protected.replaceAllMapped(
      RegExp(r'\b([A-Z])\.(?=\s+[A-Z])'), (m) => '${m[1]}');

  final out = <String>[];
  for (var part in protected.split(_sentEnd)) {
    tokens.forEach((token, abbr) => part = part.replaceAll(token, abbr));
    part = part.replaceAll('', '.').trim();
    if (part.isNotEmpty) out.add(part);
  }
  return out;
}

// -------------------------------------------------------------- main entry

/// "Is there anything readable here?"
///
/// Dart's `\w` is ASCII-only, unlike Python's, and this is the gate that
/// decides whether a sentence exists at all. With `\w` a Russian or Japanese
/// book paginated and displayed perfectly and had ZERO sentences, so
/// narration, highlighting, progress and the resume position all silently
/// did nothing. `unicode: true` alone does not change what `\w` means —
/// the class has to be spelled out.
final RegExp _hasWord = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Build the display document and its sentence list from raw text.
Document parseDocument(String raw) {
  final blocks = _toBlocks(raw);
  final parts = <String>[];
  final sentences = <Sentence>[];
  var offset = 0;

  for (var b = 0; b < blocks.length; b++) {
    final (blockText, isHeading) = blocks[b];
    if (parts.isNotEmpty) {
      parts.add('\n\n');
      offset += 2;
    }
    final sents = isHeading ? [blockText] : splitSentences(blockText);
    for (var i = 0; i < sents.length; i++) {
      if (i > 0) {
        parts.add(' ');
        offset += 1;
      }
      final start = offset;
      parts.add(sents[i]);
      offset += sents[i].length;

      final lastInBlock = i == sents.length - 1;
      final pause = isHeading
          ? pauseHeading
          : (lastInBlock ? pauseParagraph : pauseSentence);
      final speak = normalizeSpeak(sents[i]);
      if (speak.isNotEmpty && _hasWord.hasMatch(speak)) {
        sentences.add(Sentence(
          text: sents[i],
          speak: speak,
          start: start,
          end: offset,
          block: b,
          isHeading: isHeading,
          pauseAfter: pause,
        ));
      }
    }
  }
  return Document(parts.join(), sentences);
}
