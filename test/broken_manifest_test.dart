/// An epub whose manifest promises a file the zip does not contain.
///
/// Kobo's exporter ships books like this — a manifest line for a kobo.js it
/// never packed. It cost the desktop a whole novel (ebooklib reads every
/// manifest entry as the book opens, so one absent script raised out of the
/// text, the metadata AND the cover). This side survives it by construction:
/// it walks the SPINE and skips a href it cannot decode. That is worth a
/// test rather than a claim, because "skip the missing one" and "skip the
/// missing one and quietly lose a chapter with it" look identical until
/// someone counts the words.
library;

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/loaders.dart';

const _container = '''<?xml version="1.0"?>
<container version="1.0"
  xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf"
      media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';

String _opf(String items, String refs) => '''<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0"
  unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>The Book That Would Not Open</dc:title>
  </metadata>
  <manifest>
$items
  </manifest>
  <spine>
$refs
  </spine>
</package>''';

String _chapter(int n) =>
    "<html xmlns='http://www.w3.org/1999/xhtml'><body><h1>Chapter $n</h1>"
    "<p>${'Body of chapter $n. ' * 20}</p></body></html>";

/// An epub listing [missing] in its manifest without packing it.
File _epub(Directory dir, String name,
    {List<String> missing = const ['Misc/kobo.js'],
    bool ghostInSpine = false,
    int chapters = 2}) {
  final items = <String>[];
  final refs = <String>[];
  for (var n = 1; n <= chapters; n++) {
    items.add('    <item id="c$n" href="c$n.xhtml" '
        'media-type="application/xhtml+xml"/>');
    refs.add('    <itemref idref="c$n"/>');
  }
  for (var i = 0; i < missing.length; i++) {
    items.add('    <item id="ghost$i" href="${missing[i]}" '
        'media-type="application/xhtml+xml"/>');
    if (ghostInSpine) refs.add('    <itemref idref="ghost$i"/>');
  }

  final a = Archive();
  void add(String path, String body) {
    final bytes = body.codeUnits;
    a.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  add('mimetype', 'application/epub+zip');
  add('META-INF/container.xml', _container);
  add('OEBPS/content.opf', _opf(items.join('\n'), refs.join('\n')));
  for (var n = 1; n <= chapters; n++) {
    add('OEBPS/c$n.xhtml', _chapter(n));
  }

  final file = File('${dir.path}/$name')
    ..writeAsBytesSync(ZipEncoder().encode(a)!);
  return file;
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('grimmic_manifest'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a manifest-only ghost costs the book nothing', () {
    final broken = _epub(tmp, 'broken.epub');
    final whole = _epub(tmp, 'whole.epub', missing: const []);
    // byte-for-byte the same reading, not merely "it opened"
    expect(loadEpub(broken, trim: false), loadEpub(whole, trim: false));
  });

  test('a ghost in the SPINE is skipped, not fatal', () {
    // the shape that would actually reach the read loop
    final broken = _epub(tmp, 'spine.epub', ghostInSpine: true);
    final text = loadEpub(broken, trim: false);
    expect(text, contains('Chapter 1'));
    expect(text, contains('Body of chapter 2.'));
  });

  test('several missing files still leave every real chapter', () {
    final broken = _epub(tmp, 'worse.epub',
        missing: const ['Misc/kobo.js', 'Styles/gone.css', 'img/nope.png'],
        ghostInSpine: true,
        chapters: 4);
    final text = loadEpub(broken, trim: false);
    for (var n = 1; n <= 4; n++) {
      expect(text, contains('Chapter $n'), reason: 'lost chapter $n');
    }
  });

  test('skipping the ghost does not skip its neighbour', () {
    // the off-by-one this could hide: drop the ghost AND the file after it
    final broken = _epub(tmp, 'neighbour.epub', ghostInSpine: true,
        chapters: 3);
    final whole = _epub(tmp, 'clean.epub', missing: const [], chapters: 3);
    expect(loadEpub(broken, trim: false), loadEpub(whole, trim: false));
  });
}
