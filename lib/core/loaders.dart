/// Turn a book file into raw text for the [textproc] pipeline.
/// Ported from the desktop's reader/loaders.py so both produce the same
/// input, and therefore the same sentence offsets.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:path/path.dart' as p;

/// Windows-1252's own characters in 0x80..0x9F, where Latin-1 has controls.
/// This is the range that carries curly quotes, the em dash and the
/// ellipsis, which is most of the punctuation in a Windows-authored text
/// file. 0 means "not assigned" and falls through to Latin-1.
const List<int> _cp1252High = [
  0x20AC, 0, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0, 0x017D, 0,
  0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0, 0x017E, 0x0178,
];

/// Decode as Windows-1252, the encoding a Windows text editor actually
/// writes. Latin-1 alone turns a curly quote into a C1 control character,
/// which then survives all the way into the text handed to the voice.
String _decodeCp1252(List<int> bytes) {
  final out = StringBuffer();
  for (final b in bytes) {
    if (b >= 0x80 && b <= 0x9F) {
      final mapped = _cp1252High[b - 0x80];
      out.writeCharCode(mapped == 0 ? b : mapped);
    } else {
      out.writeCharCode(b);
    }
  }
  return out.toString();
}

/// Text files, trying the same encodings the desktop tries: utf-8, then
/// utf-8-with-BOM, then cp1252.
String loadTxt(File file) {
  final bytes = file.readAsBytesSync();
  // A BOM is valid UTF-8, so it decodes rather than throwing — it has to be
  // stripped up front or it becomes a zero-width space in the first word.
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    try {
      return utf8.decode(bytes.sublist(3));
    } on FormatException {
      // fall through to the single-byte decode
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _decodeCp1252(bytes); // never throws
  }
}

/// The blocks the desktop keeps from each chapter, in document order.
const _blockTags = ['h1', 'h2', 'h3', 'h4', 'p', 'li', 'blockquote'];
const _dropTags = ['script', 'style', 'sup'];

/// What an illustration is wrapped in. Gutenberg's Ebookmaker never emits
/// <figure>; it uses these classes, with the caption and the plate credit as
/// paragraphs inside. We do not render the images, so their captions are
/// stranded text — and Mimic reads them aloud, plate credit and all:
/// "Copyright 1894 by George Allen", twenty-two times through Pride and
/// Prejudice. A caption is also short and unpunctuated, so the heading
/// heuristic promotes it, and it turns up in the chapter list too.
const _figureClasses = {
  'figcenter', 'figleft', 'figright', 'fig', 'figure',
  'caption', 'illustration', 'illus',
};

/// The printed page numbers, carried over as markers. In some editions the
/// marker holds the VISIBLE number and sits inside a sentence:
///
///   <p>"That is quite all right, Doctor, I
///   <span class="pagenum"><a id="page_296"/>296</span>
///   don't expect you to touch it.</p>
///
/// which the reader shows as "...Doctor, I 296 don't expect..." and Mimic
/// reads the 296 out loud. Seventy-five of them in one book, a hundred in
/// another. They address a paper page that is not being reproduced.
///
/// They also made the two apps disagree: `<a id="page_296"/>` is not a void
/// element, so one parser treats it as self-closing and the other as an open
/// tag, which changes how the text around it is split.
final _pageMarker = RegExp(r'pagenum|pageno', caseSensitive: false);

/// Stripped from the MARKUP, before the parser sees it.
///
/// `<a id="page_296"/>` is written self-closing, and `a` is not a void
/// element. The desktop's parser reads it as self-closing and leaves the
/// number inside the span; this one reads it as an open tag, and its repair
/// pulls the number OUT of the span and re-opens a second anchor around the
/// prose that follows — so the span parses EMPTY here and full there, and no
/// selector means the same thing to both. Cutting the markup by hand is
/// parser-independent, which is what byte-parity needs.
/// ONLY the empty self-closing anchor, never the span around it. Matching
/// the span meant `.*?</span>`, which runs to the NEXT closing tag when a
/// span is left open — and that deleted eighty-eight thousand characters of
/// The Tale of Genji, chapter headings included. The anchor holds no text,
/// so removing it can cost nothing; with it gone both parsers agree about
/// the span, and the ordinary class rule can take that.
final _pageMarkup = RegExp(
    r'<a[^>]*\bid="(?:[Pp]age[_ ]?\d+|[Pp]g\d+)"[^>]*/>',
    caseSensitive: false);

String _stripPageMarkup(String markup) => markup.replaceAll(_pageMarkup, ' ');

/// Gutenberg's own header and footer, as ELEMENTS. Both are properly
/// closed, so removing them means the same thing to any parser.
const _pgBoilerplateIds = {
  'pg-header', 'pg-footer', 'pg-start-separator', 'pg-end-separator',
  'pg-machine-header',
};
final _pgBoilerplateClass =
    RegExp(r'pg-boilerplate|pgheader', caseSensitive: false);

void _dropPgBoilerplate(dom.Document chapter) {
  final doomed = <dom.Element>[];
  for (final el in chapter.querySelectorAll('[id]')) {
    if (_pgBoilerplateIds.contains(
        (el.attributes['id'] ?? '').toLowerCase())) {
      doomed.add(el);
    }
  }
  for (final el in chapter.querySelectorAll('[class]')) {
    final classes =
        (el.attributes['class'] ?? '').toLowerCase().split(RegExp(r'\s+'));
    if (classes.any(_pgBoilerplateClass.hasMatch)) doomed.add(el);
  }
  for (final el in doomed) {
    el.remove();
  }
}

/// The plate credit under an illustration — the only part of a caption that
/// is not the book's own words.
///
/// The caption itself STAYS. It was printed in the edition, and removing it
/// threw away real text: a Boethius volume captions its frontispiece with
/// the full transcription of the inscription on the diptych, which is
/// content by any reading. So the picture goes, the credit under it goes,
/// and what the book actually says about the picture remains.
final _plateCredit = RegExp(
    r'copyright|all rights reserved|by permission|photo(?:graph)? by'
    r'|reproduced by|from a (?:photograph|painting|drawing) by',
    caseSensitive: false);

/// A line is only a credit if it is MOSTLY the credit.
///
/// "[Copyright 1894 by George Allen.]" is nothing else. But a photographer
/// is often named inside a caption that also carries its title —
/// "OUTPOSTS OF THE ALLEGHENIES. (Photograph by W. H. Rau.) Frontispiece" —
/// and taking the whole line to get the credit throws the caption away with
/// it, which is the thing this rule was corrected not to do.
const _creditShare = 0.6;

bool _isPlateCredit(String text) {
  final m = _plateCredit.firstMatch(text);
  if (m == null) return false;
  return (text.length - m.start) >= text.length * _creditShare;
}

/// Remove the plate credits, and the page markers. Keep the captions.
void _dropFigures(dom.Document chapter) {
  final doomed = <dom.Element>[];

  // page markers go entirely: they are a printed page number, not words
  for (final el in chapter.querySelectorAll('[class]')) {
    final classes =
        (el.attributes['class'] ?? '').toLowerCase().split(RegExp(r'\s+'));
    if (classes.any(_pageMarker.hasMatch)) doomed.add(el);
  }

  // inside an illustration, only the credit line
  final figures = <dom.Element>[];
  for (final tag in ['figure', 'figcaption']) {
    figures.addAll(chapter.querySelectorAll(tag));
  }
  for (final el in chapter.querySelectorAll('[class]')) {
    final classes =
        (el.attributes['class'] ?? '').toLowerCase().split(RegExp(r'\s+'));
    if (classes.any(_figureClasses.contains)) figures.add(el);
  }
  for (final fig in figures) {
    for (final block
        in fig.querySelectorAll('p,h1,h2,h3,h4,li,blockquote')) {
      final text = block.text.trim();
      if (text.isNotEmpty && _isPlateCredit(text)) doomed.add(block);
    }
  }

  for (final el in doomed) {
    el.remove();
  }
}

/// BeautifulSoup's get_text(sep, strip=True): join every descendant's
/// trimmed text with [sep]. The desktop uses ' ' for block elements and
/// '\n' for the whole-chapter fallback, so the separator is a parameter.
String _textOf(dom.Node el, {String sep = ' '}) {
  final parts = <String>[];
  void walk(dom.Node n) {
    if (n is dom.Text) {
      final t = n.text.trim();
      if (t.isNotEmpty) parts.add(t);
    }
    for (final c in n.nodes) {
      walk(c);
    }
  }

  walk(el);
  // No whitespace collapsing: strip=True trims each text node's ENDS and
  // leaves its interior alone, so indentation inside a single node survives.
  // (textproc collapses per block later anyway; matching here keeps the two
  // extractions byte-identical, which is what makes offsets comparable.)
  return parts.join(sep).trim();
}

/// Project Gutenberg fences every book between these two lines. They are the
/// only reliable statement of where the book itself begins and ends — what
/// surrounds them is a catalogue entry and a licence, neither written by the
/// author, and both of which Mimic will otherwise read out.
final _pgStart =
    RegExp(r'\*\*\*\s*START OF TH(?:E|IS) PROJECT GUTENBERG[^\r\n]*',
        caseSensitive: false);
final _pgEnd = RegExp(
    r'\*\*\*\s*END OF TH(?:E|IS) PROJECT GUTENBERG[^\r\n]*',
    caseSensitive: false);

/// A fence is only believed where a fence belongs: the header sits at the
/// very top and the licence at the very bottom. A START found deep in the
/// text is a book QUOTING the marker, and cutting there would take the book
/// with it. Both a fraction and a byte count, because "the first quarter" is
/// the wrong test for a short book and "the first ten thousand characters"
/// is the wrong test for the Bible.
const _headRoom = 0.25;
const _headBytes = 10000;
const _tailBytes = 60000;

/// The smallest share of a file that could still plausibly BE the book.
const _minKept = 0.10;

/// Cut everything outside the Gutenberg fences.
///
/// Returns [text] unchanged when there are no fences, which is every book
/// that did not come from Gutenberg — your own .txt, a .md manual.
String trimBoilerplate(String text) {
  if (text.isEmpty) return text;
  final n = text.length;
  final headLimit = math.max(n * _headRoom, _headBytes.toDouble());
  final tailLimit =
      math.min(n * (1 - _headRoom), math.max(0, n - _tailBytes).toDouble());

  final start = _pgStart.firstMatch(text);
  final a = (start != null && start.start <= headLimit) ? start.end : 0;

  var b = n;
  for (final m in _pgEnd.allMatches(text)) {
    if (m.start >= tailLimit && m.start >= a) b = m.start;
  }
  if (b <= a) return text; // fences crossed: trust neither
  if (a == 0 && b == n) return text; // nothing to do; leave the whitespace
  // Whatever the fences claim, a book is not a tenth of the file it came in.
  if ((b - a) < n * _minKept) return text;
  return text.substring(a, b).replaceAll(RegExp(r'^\n+|\n+$'), '');
}

/// Gutenberg's own credits, which open the book before the author does: the
/// transcriber, the proofreading team, and the picker that lists other
/// editions of the same title. They are read aloud first, every time.
///
/// Matched ONLY at the very start. "Produced by" is also ordinary English —
/// "produced by the subtle moisture thrown off by the whale" in Moby-Dick,
/// "produced by the entrance of servants" in Pride and Prejudice — and a
/// rule that matched it anywhere would cut a sentence out of the middle of
/// four books in a corpus of fifteen. Every real credit sits at character
/// nought; every false positive is past a third of the way in.
final _creditBlock = RegExp(
    r'^\s*(?:##\s*)?(?:'
    r'e-?text (?:prepared|produced) by|'
    r'produced by|'
    r'transcribed from|'
    r'this e-?book was (?:prepared|produced) by|'
    r'there are (?:\w+) editions of this ebook|'
    r'various characteristics of each ebook|'
    r'click on any of the filenumbers'
    // the old-style header, from books that predate the pg-header div:
    // "The Project Gutenberg eBook, Emmeline, by Charlotte Turner Smith"
    r'|the project gutenberg (?:e-?book|etext)'
    // and notes that describe themselves without opening with the label
    r'|cover (?:image )?created by (?:the )?transcriber'
    r'|please see the transcriber'
    r')',
    caseSensitive: false);

/// A credit often runs across a paragraph break, mid-way through a list of
/// names — "Produced by Anne Soulard, Juliet Sutherland, Charles" /
/// "Bidwell, and the Online Distributed Proofreading Team" — so the opening
/// form is not enough on its own.
final _creditTail = RegExp(
    r'distributed proofread|proofreading team|pglaf\.org|'
    r'gutenberg\.net|from images (?:generously )?made available',
    caseSensitive: false);

/// How far in a leading credit may reasonably start.
const _creditWindow = 2000;

/// Drop Gutenberg's credit blocks from the head of a book.
///
/// Stops at the first block that is not one, so the author's first line is
/// never at risk — and never looks beyond the opening of the text.
String stripLeadingCredits(String text) {
  if (text.isEmpty) return text;
  final blocks = text.split('\n\n');
  var keep = 0;
  var seen = 0;
  for (final block in blocks) {
    if (seen > _creditWindow) break;
    if (block.trim().isEmpty) {
      keep++;
      seen += block.length + 2;
      continue;
    }
    if (!(_creditBlock.hasMatch(block) || _creditTail.hasMatch(block))) break;
    keep++;
    seen += block.length + 2;
  }
  if (keep == 0) return text;
  return blocks.sublist(keep).join('\n\n').replaceFirst(RegExp(r'^\n+'), '');
}

/// The printer's and publisher's matter on a title page: the copyright
/// line, the reservation of rights, where it was set and printed. A third of
/// the catalogue opens on a block of it —
///
///   "GROSSET & DUNLAP Publishers New York COPYRIGHT, 1954, BY ROCKHILL
///    RADIO ALL RIGHTS RESERVED PRINTED IN THE UNITED STATES"
///
/// — read out before the first line of the book.
///
/// Only the explicit legal and printing phrases, never a publisher's NAME on
/// its own: "The Macmillan Company" as a line by itself is indistinguishable
/// from a heading, and this must not be the rule that eats one.
final _publisherBlock = RegExp(
    r'all rights reserved'
    r'|copyright\s*,?\s*(?:©\s*)?\d{4}'
    r'|copyright\s*,?\s*(?:©\s*)?by\b'
    r'|printed (?:and bound )?in (?:the )?(?:u\.?\s?s\.?a?\b|united states'
    r'|great britain|england)'
    r'|set up and electrotyped|electrotyped and printed'
    r'|press(?:work)? of\b|printed by\b|composed and printed'
    r'|published\s+\w+\s+\d{4}\b'
    r'|first (?:published|printing|edition)\s*,?\s*\d{4}',
    caseSensitive: false);

/// How far into a book the title page can reasonably reach.
///
/// This does NOT scale up with the book. It was max(3%, 5000) once, and
/// three per cent of an 867,000-character book is twenty-six thousand
/// characters — chapter one — where it found "printed by" in a sentence and
/// deleted the paragraph around it.
///
/// And a notice is one or two lines. A block of two thousand characters is
/// prose whatever it happens to contain, so length is the second guard.
const _publisherWindowMax = 6000;
const _publisherWindowMin = 1500;
const _publisherWindowFraction = 0.05;
/// A notice is a line or two. Every legitimate one across forty audited
/// books was 156 characters or fewer.
///
/// This was 600, and at 600 it removed a scholarly bibliography from Hero
/// and Leander — an editor listing the 1598, 1613, 1629 and 1637 editions,
/// each quoting its historical title page: "London, Printed by Adam Islip,
/// for Edward Blunt. 1598." Four blocks of 222 to 549 characters, real
/// editorial prose, taken because a title page from 1598 says "Printed by".
/// The same trap as "produced by", in a different costume.
const _publisherBlockMax = 200;

/// Drop copyright and printing notices from a book's title page.
String stripPublisherMatter(String text) {
  if (text.isEmpty) return text;
  final window = math
      .min(_publisherWindowMax.toDouble(),
          math.max(_publisherWindowMin.toDouble(),
              text.length * _publisherWindowFraction));
  final blocks = text.split('\n\n');
  final out = <String>[];
  var seen = 0;
  var dropped = false;
  for (final block in blocks) {
    if (seen <= window &&
        block.trim().isNotEmpty &&
        block.length <= _publisherBlockMax &&
        _publisherBlock.hasMatch(block)) {
      dropped = true;
    } else {
      out.add(block);
    }
    seen += block.length + 2;
  }
  if (!dropped) return text;
  return out.join('\n\n').replaceFirst(RegExp(r'^\n+'), '');
}

/// The transcriber's own notes — what they corrected, how they handled the
/// printer's quirks, where the cover image came from. One book in six opens
/// on one, and Mimic reads it out before the first line.
///
/// Matched on the LABEL, because there is no reliable markup: across 160
/// books it sits in a <p> seventeen times, a heading fifteen, and a <b> or
/// <small> the rest, with no class at all in thirty-three. The label itself
/// is unambiguous — no author writes "Transcriber's Note" in their prose —
/// and it is only ever believed at the head or the tail, which is where all
/// 43 of them were: twenty-eight at the front, fifteen at the back, none in
/// between.
final _transcriber = RegExp(
    r"^\s*(?:##\s*)?[\[\(]?\s*transcriber'?\u2019?s?\s*(?:note|notes)\b",
    caseSensitive: false);

const _noteBlockMax = 400;
const _noteRunMax = 12;
/// Five per cent of a short book is a few characters, which never reaches
/// the note at all — so a floor, as the credit window has.
const _noteHead = 0.05;
const _noteHeadMin = 3000;
const _noteTail = 0.90;
const _noteTailMax = 0.08;

/// Remove the transcriber's notes from the head or the tail of a book.
String stripTranscriberNotes(String text) {
  if (text.isEmpty) return text;
  final blocks = text.split('\n\n');
  if (blocks.isEmpty) return text;
  final n = text.length;
  final drop = <int>{};

  // the head: the labelled block, then the short remarks after it
  var seen = 0;
  int? headAt;
  for (var i = 0; i < blocks.length; i++) {
    if (seen > math.max(n * _noteHead, _noteHeadMin.toDouble())) break;
    if (_transcriber.hasMatch(blocks[i])) {
      headAt = i;
      break;
    }
    seen += blocks[i].length + 2;
  }
  if (headAt != null) {
    drop.add(headAt);
    final end = (headAt + 1 + _noteRunMax) < blocks.length
        ? headAt + 1 + _noteRunMax
        : blocks.length;
    for (var j = headAt + 1; j < end; j++) {
      final b = blocks[j];
      if (b.trim().isEmpty) {
        drop.add(j);
        continue;
      }
      // a heading or anything of length is the book starting
      if (b.trimLeft().startsWith('##') || b.length > _noteBlockMax) break;
      drop.add(j);
    }
  }

  // the tail: the label and everything after it, within reason
  seen = 0;
  int? tailAt;
  for (var i = 0; i < blocks.length; i++) {
    if (seen >= n * _noteTail && _transcriber.hasMatch(blocks[i])) {
      tailAt = i;
      break;
    }
    seen += blocks[i].length + 2;
  }
  if (tailAt != null) {
    var removed = 0;
    for (var i = tailAt; i < blocks.length; i++) {
      removed += blocks[i].length + 2;
    }
    if (removed <= n * _noteTailMax) {
      for (var i = tailAt; i < blocks.length; i++) {
        drop.add(i);
      }
    }
  }

  if (drop.isEmpty) return text;
  final kept = <String>[];
  for (var i = 0; i < blocks.length; i++) {
    if (!drop.contains(i)) kept.add(blocks[i]);
  }
  return kept.join('\n\n').replaceAll(RegExp(r'^\n+|\n+$'), '');
}

/// Drop the spine files outside the fences, and cut the two holding them.
///
/// Judged by CHARACTERS, never by how many spine files are left over.
/// Treasure Island keeps its last chapter and its end fence in file 36 of
/// 81, then forty-four four-byte files that each say "back" — footnote
/// anchors. Counting files, that trim looks like it discards half the book.
List<String> _fenceParts(List<String> html) {
  int? first;
  int? last;
  for (var i = 0; i < html.length; i++) {
    if (first == null && _pgStart.hasMatch(html[i])) first = i;
    if (_pgEnd.hasMatch(html[i])) last = i;
  }
  if (first == null && last == null) return html; // not a Gutenberg book

  final lo = first ?? 0;
  final hi = last ?? html.length - 1;
  if (hi < lo) return html; // fences crossed: trust neither

  // The files are selected here; what to cut INSIDE the two that hold the
  // fences is left to the DOM.
  //
  // This used to slice the markup at the marker. Slicing a document in half
  // leaves unbalanced tags, and the two apps' parsers repair them
  // differently — which is how The Ghost in the Tower kept its
  // transcriber's notes on the desktop and lost them here. Gutenberg wraps
  // its matter in properly-closed pg-boilerplate divs (67 books of 67), so
  // removing those as elements is well-formed and means the same thing to
  // both parsers.
  final kept = html.sublist(lo, hi + 1);
  final keptLen = kept.fold<int>(0, (s, k) => s + k.length);
  final allLen = html.fold<int>(0, (s, h) => s + h.length);
  if (keptLen < allLen * _minKept) return html;
  return kept;
}

/// EPUB: a zip of xhtml. Read the spine in order and keep block structure.
String loadEpub(File file, {bool trim = true, bool dropPublisher = true}) {
  final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
  final files = <String, ArchiveFile>{};
  for (final f in archive.files) {
    if (f.isFile) files[f.name] = f;
  }

  String? decode(String name) {
    final f = files[name];
    if (f == null) return null;
    try {
      return utf8.decode(f.content as List<int>, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  // container.xml -> the OPF package document
  String? opfPath;
  final container = decode('META-INF/container.xml');
  if (container != null) {
    final m = RegExp(r'full-path\s*=\s*"([^"]+)"').firstMatch(container);
    opfPath = m?.group(1);
  }
  opfPath ??= files.keys.firstWhere((k) => k.toLowerCase().endsWith('.opf'),
      orElse: () => '');
  if (opfPath.isEmpty) return '';

  final opf = decode(opfPath);
  if (opf == null) return '';
  final base = p.url.dirname(opfPath);
  final doc = html.parse(opf);

  // NOTE: flat tag queries, never child combinators. The OPF is XML and this
  // is an HTML parser: self-closing <item/> tags are read as *open* tags, so
  // every item ends up nested inside the one before it and
  // 'manifest > item' finds exactly one element out of thirty-one. The tag
  // names are unambiguous in an OPF, so a flat search is both correct and
  // safe.
  final manifest = <String, String>{};
  final mediaTypes = <String, String>{};
  for (final item in doc.querySelectorAll('item')) {
    final id = item.attributes['id'];
    final href = item.attributes['href'];
    if (id != null && href != null) manifest[id] = href;
    if (href != null) {
      mediaTypes[href] = (item.attributes['media-type'] ?? '').toLowerCase();
    }
  }

  // SPINE ORDER is the reading order. The desktop iterates the manifest
  // instead, which is usually the same but not guaranteed; spine is correct
  // and is what every reader uses.
  final hrefs = <String>[];
  for (final ref in doc.querySelectorAll('itemref')) {
    final href = manifest[ref.attributes['idref']];
    if (href != null) hrefs.add(href);
  }
  if (hrefs.isEmpty) hrefs.addAll(manifest.values);

  // Collect the markup FIRST. The fences sit in bare text nodes, and the
  // extraction below keeps only headings, paragraphs, list items and quotes
  // — so by the time there is text to search, the catalogue entry and the
  // licence have survived as <p> and the markers delimiting them have not.
  final raw = <String>[];
  for (final href in hrefs) {
    final clean = Uri.decodeFull(href.split('#').first);
    final full = base.isEmpty ? clean : p.url.normalize('$base/$clean');
    final content = decode(full) ?? decode(clean);
    if (content == null) continue;
    // Dispatch on the OPF's declared media type, not the file extension.
    // A spine item legitimately named "chapter2.xml" with media-type
    // application/xhtml+xml is real content; an extension test drops it
    // silently and the reader loses a chapter with no error.
    final type = mediaTypes[href] ?? '';
    final looksXhtml =
        RegExp(r'\.x?html?$', caseSensitive: false).hasMatch(full);
    if (!looksXhtml && !type.contains('xhtml') && !type.contains('html')) {
      continue;
    }
    raw.add(content);
  }

  final parts = <String>[];
  for (final content in trim ? _fenceParts(raw) : raw) {
    final chapter = html.parse(trim ? _stripPageMarkup(content) : content);
    for (final tag in _dropTags) {
      for (final el in chapter.querySelectorAll(tag)) {
        el.remove();
      }
    }
    if (trim) {
      _dropPgBoilerplate(chapter);
      _dropFigures(chapter);
    }
    final chunks = <String>[];
    for (final el in chapter.querySelectorAll(_blockTags.join(','))) {
      final t = _textOf(el);
      if (t.isEmpty) continue;
      // '##' lets textproc recognise it as a heading, same as the desktop
      chunks.add(el.localName!.startsWith('h') ? '## $t' : t);
    }
    if (chunks.isEmpty) {
      // whole-item fallback: newline-joined, as the desktop does
      final t = _textOf(chapter.body ?? chapter.documentElement!, sep: '\n');
      if (t.isNotEmpty) chunks.add(t);
    }
    parts.add(chunks.join('\n\n'));
  }
  var text = parts.where((s) => s.trim().isNotEmpty).join('\n\n');
  if (!trim) return text;
  text = stripTranscriberNotes(stripLeadingCredits(text));
  return dropPublisher ? stripPublisherMatter(text) : text;
}

/// Dispatch on extension, like the desktop's load_file().
///
/// [trim] cuts the publisher's matter off both ends. A file with no fences
/// comes back exactly as it was.
String loadFile(File file, {bool trim = true, bool dropPublisher = true}) {
  final ext = p.extension(file.path).toLowerCase();
  if (ext == '.epub') {
    return loadEpub(file, trim: trim, dropPublisher: dropPublisher);
  }
  final text = loadTxt(file);
  // plain-text Gutenberg books carry the fences in the text itself
  if (!trim) return text;
  final cut = stripTranscriberNotes(stripLeadingCredits(trimBoilerplate(text)));
  return dropPublisher ? stripPublisherMatter(cut) : cut;
}

/// What an epub says about itself.
class BookMeta {
  const BookMeta({this.title = '', this.author = '', this.cover});
  final String title;
  final String author;

  /// The cover image bytes, if the epub declares one.
  final Uint8List? cover;

  bool get isEmpty => title.isEmpty && author.isEmpty && cover == null;
}

/// Title, author and cover from an epub's OPF.
///
/// Without this every sideloaded book is called after its filename —
/// "pg1342-images" — with no author and a drawn placeholder for a cover.
BookMeta readEpubMeta(File file) {
  try {
    return readEpubMetaBytes(file.readAsBytesSync());
  } catch (_) {
    return const BookMeta();
  }
}

/// The same, for an epub that arrived as bytes rather than as a file — a
/// share from another app, or a download.
BookMeta readEpubMetaBytes(List<int> data) {
  try {
    final archive = ZipDecoder().decodeBytes(data);
    final files = <String, ArchiveFile>{};
    for (final f in archive.files) {
      if (f.isFile) files[f.name] = f;
    }
    String? decode(String name) {
      final f = files[name];
      if (f == null) return null;
      return utf8.decode(f.content as List<int>, allowMalformed: true);
    }

    String? opfPath;
    final container = decode('META-INF/container.xml');
    if (container != null) {
      opfPath =
          RegExp(r'full-path\s*=\s*"([^"]+)"').firstMatch(container)?.group(1);
    }
    opfPath ??= files.keys.firstWhere(
        (k) => k.toLowerCase().endsWith('.opf'),
        orElse: () => '');
    if (opfPath.isEmpty) return const BookMeta();
    final opf = decode(opfPath);
    if (opf == null) return const BookMeta();

    final doc = html.parse(opf);
    final base = p.url.dirname(opfPath);

    String pick(String tag) {
      for (final el in doc.querySelectorAll(tag)) {
        final t = el.text.trim();
        if (t.isNotEmpty) return t.replaceAll(RegExp(r'\s+'), ' ');
      }
      return '';
    }

    final title = pick('dc\\:title').isNotEmpty
        ? pick('dc\\:title')
        : pick('title');
    var author = pick('dc\\:creator').isNotEmpty
        ? pick('dc\\:creator')
        : pick('creator');
    author = flipAuthorName(author);

    // The cover is found two ways in the wild: <meta name="cover" content=
    // "id"> pointing into the manifest, or a manifest item whose properties
    // say "cover-image". Try both, then fall back to an id containing
    // "cover" with an image media type.
    String? coverHref;
    String? coverId;
    for (final m in doc.querySelectorAll('meta')) {
      if ((m.attributes['name'] ?? '').toLowerCase() == 'cover') {
        coverId = m.attributes['content'];
      }
    }
    for (final item in doc.querySelectorAll('item')) {
      final id = item.attributes['id'] ?? '';
      final href = item.attributes['href'];
      final type = (item.attributes['media-type'] ?? '').toLowerCase();
      final props = (item.attributes['properties'] ?? '').toLowerCase();
      if (href == null || !type.startsWith('image/')) continue;
      if (id == coverId || props.contains('cover-image')) {
        coverHref = href;
        break;
      }
      coverHref ??= id.toLowerCase().contains('cover') ? href : null;
    }

    Uint8List? cover;
    if (coverHref != null) {
      final clean = Uri.decodeFull(coverHref.split('#').first);
      final full = base.isEmpty ? clean : p.url.normalize('$base/$clean');
      final f = files[full] ?? files[clean];
      if (f != null) cover = Uint8List.fromList(f.content as List<int>);
    }

    return BookMeta(title: title, author: author, cover: cover);
  } catch (_) {
    // a book we cannot describe is still a book we can read
    return const BookMeta();
  }
}

/// "Baum, L. Frank, 1856-1919" reads as "L. Frank Baum".
String flipAuthorName(String name) {
  final n = name.trim();
  final i = n.indexOf(',');
  if (i <= 0) return n;
  final last = n.substring(0, i).trim();
  final first = n.substring(i + 1).trim();
  if (first.isEmpty) return last;
  // drop trailing life dates, with the comma that introduces them
  final clean = first
      .replaceAll(RegExp(r',?\s*\d{1,4}\??\s*-\s*\d{0,4}\??\s*$'), '')
      .replaceAll(RegExp(r'[,\s]+$'), '');
  if (clean.isEmpty) return last;
  return '$clean $last'.trim();
}
