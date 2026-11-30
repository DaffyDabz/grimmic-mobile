/// Manga: reading a CBZ, and the viewer it opens in.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/manga.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/store.dart';
import 'package:grimmic/ui/manga_screen.dart';
import 'package:grimmic/ui/reader_screen.dart';
import 'package:grimmic/ui/shelf_screen.dart';

late Directory _root;
late Library _lib;
late Settings _settings;

/// A real 1x1 PNG — Image.memory has to be able to decode it.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmM'
    'IQAAAABJRU5ErkJggg==');

/// Write a CBZ holding [names], each a decodable image.
File _cbz(String path, List<String> names, {List<String> junk = const []}) {
  final a = Archive();
  for (final n in names) {
    a.addFile(ArchiveFile.bytes(n, _png));
  }
  for (final n in junk) {
    a.addFile(ArchiveFile.bytes(n, Uint8List.fromList([1, 2, 3])));
  }
  final f = File(path)
    ..writeAsBytesSync(ZipEncoder().encode(a), flush: true);
  return f;
}

/// A volume of [n] pages, named the way a converter names them.
File _volume(String path, int n) =>
    _cbz(path, [for (var i = 1; i <= n; i++) '${i.toString().padLeft(3, '0')}.jpg']);

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_manga');
    _lib = Library(_root);
    await _lib.load();
    _settings = await Settings.load(_root);
    _settings.theme = 'ink';
    _settings.mangaRtl = true;
  });
  tearDown(() {
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  // ------------------------------------------------------------ the file

  test('page 9 comes before page 10', () {
    // A plain string sort reads "10" as less than "9" and serves the
    // volume out of order, which is the classic comic-reader bug.
    final f = _cbz('${_root.path}/o.cbz',
        ['10.jpg', '9.jpg', '1.jpg', '2.jpg', '20.jpg']);
    final v = MangaBook.open(f.path);
    expect(v.pages, ['1.jpg', '2.jpg', '9.jpg', '10.jpg', '20.jpg']);
    v.close();
  });

  test('zip junk is not a page', () {
    final f = _cbz('${_root.path}/j.cbz', ['1.jpg', '2.jpg'], junk: [
      '__MACOSX/._1.jpg',
      'Thumbs.db',
      'desktop.ini',
      '.hidden.jpg',
      'notes.txt',
    ]);
    final v = MangaBook.open(f.path);
    expect(v.pages, ['1.jpg', '2.jpg']);
    v.close();
  });

  test('a page comes back as the bytes that went in', () {
    final f = _volume('${_root.path}/v.cbz', 4);
    final v = MangaBook.open(f.path);
    expect(v.page(0), _png);
    expect(v.page(3), _png);
    expect(v.page(4), isNull, reason: 'there is no fifth page');
    expect(v.page(-1), isNull);
    v.close();
  });

  test('the same page is the same object, so it decodes once', () {
    // Image.memory keys its cache on the byte list. Handing out a fresh
    // copy each build would re-decode a full-size page on every frame.
    final f = _volume('${_root.path}/v.cbz', 3);
    final v = MangaBook.open(f.path);
    expect(identical(v.page(1), v.page(1)), isTrue);
    v.close();
  });

  test('a closed volume stops answering', () {
    final f = _volume('${_root.path}/v.cbz', 3);
    final v = MangaBook.open(f.path)..close();
    expect(v.page(0), isNull);
  });

  test('the cover is the first page, and a bad file has none', () {
    final f = _volume('${_root.path}/v.cbz', 5);
    expect(mangaCover(f.path), _png);
    expect(mangaPageCount(f.path), 5);

    File('${_root.path}/broken.cbz').writeAsBytesSync([0, 1, 2, 3]);
    expect(mangaCover('${_root.path}/broken.cbz'), isNull);
    expect(mangaCover('${_root.path}/missing.cbz'), isNull);
  });

  // ----------------------------------------------------------- the shelf

  test('a comic added to the library knows its length and its cover',
      () async {
    final f = _volume('${_root.path}/src.cbz', 7);
    final b = await _lib.addBook(f, title: 'One Piece v1');

    expect(b.isManga, isTrue);
    expect(b.total, 7, reason: 'without this its progress bar cannot move');
    expect(b.cover, isNotEmpty, reason: 'the first page is the cover');
    expect(File(_lib.coverPath(b)).existsSync(), isTrue);
  });

  test('a text book is not a comic', () async {
    final f = File('${_root.path}/plain.txt')
      ..writeAsStringSync('Once upon a time. The end.');
    final b = await _lib.addBook(f);
    expect(b.isManga, isFalse);
  });

  testWidgets('opening a comic opens the page viewer, not the reader',
      (tester) async {
    final f = _volume('${_root.path}/v.cbz', 6);
    await _lib.addBook(f, title: 'One Piece v1');

    await tester.pumpWidget(
        MaterialApp(home: ShelfScreen(settings: _settings, library: _lib)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('One Piece v1').first);
    await tester.pumpAndSettle();

    expect(find.byType(MangaScreen), findsOneWidget);
    expect(find.byType(ReaderScreen), findsNothing);
  });

  // ---------------------------------------------------------- the viewer

  Future<Book> openViewer(WidgetTester tester, {int pages = 6}) async {
    final f = _volume('${_root.path}/v.cbz', pages);
    final b = await _lib.addBook(f, title: 'One Piece v1');
    await tester.pumpWidget(MaterialApp(
        home: MangaScreen(settings: _settings, library: _lib, book: b)));
    await tester.pump();
    return b;
  }

  testWidgets('it opens on page one and says so', (tester) async {
    await openViewer(tester);
    expect(find.text('1 / 6'), findsOneWidget);
  });

  testWidgets('reading right to left, a tap on the LEFT edge goes forward',
      (tester) async {
    // This is the whole difference between manga and a western comic,
    // and getting it backwards makes the volume unreadable.
    final b = await openViewer(tester);
    final size = tester.getSize(find.byType(PageView));

    await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(find.text('2 / 6'), findsOneWidget);
    expect(b.position, 1);

    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(find.text('1 / 6'), findsOneWidget);
  });

  testWidgets('reading left to right, it is the other way round',
      (tester) async {
    _settings.mangaRtl = false;
    await openViewer(tester);
    final size = tester.getSize(find.byType(PageView));

    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(find.text('2 / 6'), findsOneWidget);
  });

  testWidgets('a swipe turns the page too, not just a tap', (tester) async {
    // The page sits inside an InteractiveViewer for pinch-zoom, which is
    // a candidate for the same horizontal drag that turns the page.
    //
    // HONEST LIMITATION: this does not discriminate the fix. The viewer
    // only enables panning once the page is actually zoomed, but this
    // test passes with panning left on permanently too — the test
    // harness's gesture arena resolves in the PageView's favour either
    // way. Verified that before writing it down. It stays because "a
    // swipe turns the page" is worth holding on to whatever the cause.
    final b = await openViewer(tester);
    final centre = tester.getCenter(find.byType(PageView));

    await tester.fling(find.byType(PageView), const Offset(300, 0), 800);
    await tester.pumpAndSettle();
    expect(b.position, 1,
        reason: 'a right-to-left volume advances on a rightward swipe');

    await tester.fling(find.byType(PageView), const Offset(-300, 0), 800);
    await tester.pumpAndSettle();
    expect(b.position, 0);
    expect(centre, isNotNull);
  });

  testWidgets('the first page cannot be turned back past', (tester) async {
    final b = await openViewer(tester);
    final size = tester.getSize(find.byType(PageView));
    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(find.text('1 / 6'), findsOneWidget);
    expect(b.position, 0);
  });

  testWidgets('where you got to is kept, and only ever ratchets forward',
      (tester) async {
    final b = await openViewer(tester);
    final size = tester.getSize(find.byType(PageView));
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    expect(b.position, 3);
    expect(b.furthest, 3);

    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(b.position, 2, reason: 'the resume spot follows the reader');
    expect(b.furthest, 3, reason: 'the high-water mark does not go back');
  });

  testWidgets('a reopened volume resumes where it was left', (tester) async {
    final f = _volume('${_root.path}/v.cbz', 20);
    final b = await _lib.addBook(f, title: 'One Piece v1');
    b.position = 11;

    await tester.pumpWidget(MaterialApp(
        home: MangaScreen(settings: _settings, library: _lib, book: b)));
    await tester.pumpAndSettle();
    expect(find.text('12 / 20'), findsOneWidget);
  });

  testWidgets('a position past the end of a shorter volume is clamped',
      (tester) async {
    // Re-adding a volume that was replaced by a shorter file used to walk
    // straight off the end of the page list.
    final f = _volume('${_root.path}/v.cbz', 4);
    final b = await _lib.addBook(f, title: 'Short');
    b.position = 99;

    await tester.pumpWidget(MaterialApp(
        home: MangaScreen(settings: _settings, library: _lib, book: b)));
    await tester.pumpAndSettle();
    expect(find.text('4 / 4'), findsOneWidget);
  });

  testWidgets('flipping the direction changes THIS book, not the shelf',
      (tester) async {
    // It used to write the app-wide setting, so turning Where's Waldo the
    // right way round turned every One Piece volume the wrong way. The
    // direction belongs to the book.
    final other = await _lib.addBook(
        _volume('${_root.path}/other.cbz', 4), title: 'Another comic');

    await openViewer(tester);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.arrow_forward), findsOneWidget,
        reason: 'the bar should show it now runs the other way');
    expect(_settings.mangaRtl, isTrue,
        reason: 'the app-wide default must be left alone');
    expect(other.rtl, isNull,
        reason: 'the comic sitting beside it must not have moved');

    final saved = await Settings.load(_root);
    expect(saved.mangaRtl, isTrue,
        reason: 'nothing about the shelf default was written');
  });

  testWidgets('the shelf bar fills from the RIGHT for a manga', (tester) async {
    // The volume is read right-to-left, so progress that grows to the
    // right runs the opposite way to the pages. This is what the reader
    // meant by "the % is backward since manga is backwards".
    final f = _volume('${_root.path}/v.cbz', 10);
    final b = await _lib.addBook(f, title: 'One Piece v1');
    b.furthest = 5;

    await tester.pumpWidget(
        MaterialApp(home: ShelfScreen(settings: _settings, library: _lib)));
    await tester.pumpAndSettle();

    final bar = tester.widget<FractionallySizedBox>(
        find.byType(FractionallySizedBox).first);
    expect(bar.alignment, Alignment.centerRight);
  });

  testWidgets('but from the left for a text book, and for a western comic',
      (tester) async {
    final t = File('${_root.path}/plain.txt')
      ..writeAsStringSync('One. Two. Three.');
    await _lib.addBook(t, title: 'A Novel');
    await tester.pumpWidget(
        MaterialApp(home: ShelfScreen(settings: _settings, library: _lib)));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FractionallySizedBox>(
                find.byType(FractionallySizedBox).first)
            .alignment,
        Alignment.centerLeft);
  });

  testWidgets('a high-water mark past the end is pulled back', (tester) async {
    // Otherwise a barely-read comic reports 100% and files itself under
    // Completed.
    final f = _volume('${_root.path}/v.cbz', 6);
    final b = await _lib.addBook(f, title: 'Short');
    b.furthest = 400;

    await tester.pumpWidget(MaterialApp(
        home: MangaScreen(settings: _settings, library: _lib, book: b)));
    await tester.pumpAndSettle();

    expect(b.furthest, 5);
    expect(b.progress, 1.0);
  });

  // ------------------------------------------------------ your place

  testWidgets('press and hold puts your place on the page you are on',
      (tester) async {
    // ONE bookmark per book, and it IS your place — not a list of notes.
    final b = await openViewer(tester, pages: 12);
    final size = tester.getSize(find.byType(PageView));
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    expect(b.furthest, 4);

    // going back and marking moves your place back — after asking
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();
    expect(find.text('Move your place back?'), findsOneWidget);
    await tester.tap(find.text('Move it'));
    await tester.pumpAndSettle();

    expect(b.furthest, 2);
    expect(_lib.marksFor(b.id).length, 1, reason: 'never more than one');
    expect(_lib.marksFor(b.id).single.idx, 2);
  });

  testWidgets('declining leaves your place where it was', (tester) async {
    final b = await openViewer(tester, pages: 12);
    final size = tester.getSize(find.byType(PageView));
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(b.furthest, 4);
  });

  testWidgets('reading on carries your bookmark with you', (tester) async {
    final b = await openViewer(tester, pages: 12);
    final size = tester.getSize(find.byType(PageView));
    for (var i = 0; i < 5; i++) {
      await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
      await tester.pumpAndSettle();
    }

    expect(b.furthest, 5);
    final marks = _lib.marksFor(b.id);
    expect(marks.length, 1, reason: 'one bookmark, wherever you have got to');
    expect(marks.single.idx, 5);
  });

  testWidgets('the ribbon is filled on your place and empty elsewhere',
      (tester) async {
    await openViewer(tester, pages: 12);
    expect(find.byIcon(Icons.bookmark), findsOneWidget);   // page 1 = place

    final size = tester.getSize(find.byType(PageView));
    await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.bookmark), findsOneWidget);   // place moved too

    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget,
        reason: 'behind your place, the ribbon is empty');
  });

  testWidgets('marking the page you are already on changes nothing',
      (tester) async {
    final b = await openViewer(tester, pages: 12);
    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();

    expect(b.furthest, 0);
    expect(_lib.marksFor(b.id).length, lessThanOrEqualTo(1));
    expect(find.textContaining('already'), findsOneWidget);
  });

  testWidgets('your place survives closing the volume', (tester) async {
    final b = await openViewer(tester, pages: 12);
    final size = tester.getSize(find.byType(PageView));
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(Offset(size.width * 0.1, size.height * 0.5));
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 3));   // the debounced save

    final reloaded = Library(_root);
    await reloaded.load();
    final again = reloaded.books.firstWhere((x) => x.id == b.id);
    expect(again.furthest, 3);
    expect(reloaded.marksFor(b.id).length, 1);
  });

  // ------------------------------------------------------- the way out

  testWidgets('the back arrow is there after the bars hide themselves',
      (tester) async {
    // The bars get out of the way of the art after a few seconds, and the
    // corner the back arrow sat in is inside the "turn the page" zone —
    // so reaching for it turned pages and there was no way back.
    await openViewer(tester, pages: 12);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    expect(find.byIcon(Icons.volume_up), findsNothing); // chrome is gone
    expect(find.text('1 / 12'), findsNothing);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget,
        reason: 'the way out must not hide with the bars');
  });

  testWidgets('the bookmark ribbon stays too, in the opposite corner',
      (tester) async {
    final b = await openViewer(tester, pages: 12);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    expect(find.text('1 / 12'), findsNothing); // the bars are gone
    // page one IS your place on a fresh volume, so the ribbon is filled
    expect(find.byIcon(Icons.bookmark), findsOneWidget);

    // and it still works from there, without falling through to the page
    await tester.tap(find.byIcon(Icons.bookmark));
    await tester.pumpAndSettle();
    expect(b.position, 0, reason: 'the tap must not turn the page');
    expect(find.textContaining('already'), findsOneWidget);
  });

  testWidgets('the two corners sit on opposite sides', (tester) async {
    await openViewer(tester, pages: 12);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    final back = tester.getCenter(find.byIcon(Icons.chevron_left));
    final mark = tester.getCenter(find.byIcon(Icons.bookmark));
    final width = tester.getSize(find.byType(PageView)).width;
    expect(back.dx, lessThan(width / 2));
    expect(mark.dx, greaterThan(width / 2));
    expect((back.dy - mark.dy).abs(), lessThan(2),
        reason: 'they should sit level with each other');
  });

  testWidgets('and pressing it goes back rather than turning a page',
      (tester) async {
    final b = await openViewer(tester, pages: 12);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();

    expect(b.position, 0, reason: 'the tap must not fall through to the page');
    expect(find.byType(MangaScreen), findsNothing);
  });

  testWidgets('a file that is not a comic says so instead of hanging',
      (tester) async {
    final f = File('${_root.path}/broken.cbz')..writeAsBytesSync([0, 1, 2]);
    final b = await _lib.addBook(f, title: 'Broken');
    await tester.pumpWidget(MaterialApp(
        home: MangaScreen(settings: _settings, library: _lib, book: b)));
    await tester.pumpAndSettle();

    expect(find.textContaining('could not be opened'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsOneWidget,
        reason: 'there must be a way back out');
  });

  testWidgets('an empty comic says so too', (tester) async {
    final f = _cbz('${_root.path}/empty.cbz', const [], junk: ['readme.txt']);
    final b = await _lib.addBook(f, title: 'Empty');
    await tester.pumpWidget(MaterialApp(
        home: MangaScreen(settings: _settings, library: _lib, book: b)));
    await tester.pumpAndSettle();
    expect(find.textContaining('no pages'), findsOneWidget);
  });
}
