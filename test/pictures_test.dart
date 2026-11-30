/// The pictures inside an epub, and the place in the text each belongs to.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/intake.dart';
import 'package:grimmic/core/loaders.dart';
import 'package:grimmic/core/pictures.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/core/textproc.dart';

/// An epub of [chapters] (xhtml bodies) and [images] (name -> size).
File _epub(String path, List<String> chapters, Map<String, int> images) {
  final a = Archive();
  void add(String name, List<int> bytes) =>
      a.addFile(ArchiveFile(name, bytes.length, bytes));
  add('META-INF/container.xml', utf8.encode(
      '<container><rootfiles><rootfile full-path="OEBPS/book.opf"/>'
      '</rootfiles></container>'));
  final items = StringBuffer(), spine = StringBuffer();
  for (var i = 0; i < chapters.length; i++) {
    items.write('<item id="c$i" href="text/c$i.xhtml" '
        'media-type="application/xhtml+xml"/>');
    spine.write('<itemref idref="c$i"/>');
    add('OEBPS/text/c$i.xhtml',
        utf8.encode('<html><body>${chapters[i]}</body></html>'));
  }
  add('OEBPS/book.opf', utf8.encode(
      '<package><metadata><dc:title>Pictures</dc:title></metadata>'
      '<manifest>$items</manifest><spine>$spine</spine></package>'));
  images.forEach((name, size) =>
      add('OEBPS/$name', Uint8List(size)..fillRange(0, size, 7)));
  final f = File(path)..writeAsBytesSync(ZipEncoder().encode(a));
  return f;
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('grimmic_pictures'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  File book() => _epub('${root.path}/b.epub', [
        '<h2>One</h2>'
            '<p><img src="../img/a.jpg"/>The dragon woke up early that day. '
            'It stretched its wings and looked about the cave.</p>'
            '<p>Nobody else was awake <img src="../img/b.jpg"/>and the '
            'morning was very quiet indeed for everybody.</p>',
        '<h2>Two</h2>'
            '<p><img src="../img/rule.png"/>Later on the dragon went out '
            'flying over the green hills again.</p>'
            '<p><img src="../img/c.jpg"/></p>',
      ], {
        'img/a.jpg': 9000,
        'img/b.jpg': 9000,
        'img/c.jpg': 9000,
        'img/rule.png': 300, // an ornament, not a picture
      });

  test('finds the pictures in reading order, ornaments left out', () {
    final found = findPictures(book().path);
    expect([for (final p in found) p.name],
        ['OEBPS/img/a.jpg', 'OEBPS/img/b.jpg', 'OEBPS/img/c.jpg']);
    expect(found[0].after.take(3), ['the', 'dragon', 'woke']);
    expect(found[1].after.take(3), ['and', 'the', 'morning']);
    expect(found[2].after, isEmpty);
  });

  test('each picture lands on the words printed after it', () {
    final f = book();
    final doc = parseDocument(loadEpub(f));
    final found = placePictures(findPictures(f.path), doc.display);
    expect(doc.display.substring(found[0].offset), startsWith('The dragon'));
    expect(doc.display.substring(found[1].offset), startsWith('and the'));
    // nothing follows the last one, so it stays with the one before
    expect(found[2].offset, found[1].offset);

    expect(pictureAt(found, 0), found[0].offset == 0 ? 0 : -1);
    expect(pictureAt(found, found[0].offset), 0);
    expect(pictureAt(found, found[1].offset - 1), 0);
    expect(pictureAt(found, doc.display.length), 2);
  });

  test('a picture is read out of the book on demand', () {
    final shelf = PictureShelf.open(book().path);
    expect(shelf.bytes('OEBPS/img/a.jpg'), hasLength(9000));
    expect(shelf.bytes('OEBPS/img/none.jpg'), isNull);
    shelf.close();
    expect(shelf.bytes('OEBPS/img/a.jpg'), isNull);
  });

  test('a file that is not an epub has no pictures and does not throw', () {
    final f = File('${root.path}/x.epub')..writeAsStringSync('not a zip');
    expect(findPictures(f.path), isEmpty);
  });

  group('books copied into the app folder', () {
    late Library library;
    late Directory inbox;
    setUp(() async {
      library = Library(Directory('${root.path}/lib')..createSync());
      await library.load();
      inbox = Directory('${root.path}/inbox')..createSync();
      inboxFolder = () async => inbox.path;
    });

    test('are shelved once, and a newer copy replaces the old in place',
        () async {
      File('${inbox.path}/Tale.txt').writeAsStringSync('A short tale.');
      File('${inbox.path}/notes.pdf').writeAsStringSync('not readable');
      expect(await collectInbox(library), 1);
      expect(await collectInbox(library), 0);
      expect(library.books, hasLength(1));

      File('${inbox.path}/Tale.txt')
          .writeAsStringSync('A short tale, made longer.');
      expect(await collectInbox(library), 1);
      expect(library.books, hasLength(1));
      expect(File(library.bookPath(library.books.single)).readAsStringSync(),
          'A short tale, made longer.');
    });

    test('no folder means nothing to do', () async {
      inboxFolder = () async => null;
      expect(await collectInbox(library), 0);
    });
  });
}
