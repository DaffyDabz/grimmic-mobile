/// The Library — horizontal shelf strips of book cards, like the desktop.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:path/path.dart' as p;

import '../core/build_flags.dart';
import '../core/intake.dart';
import '../core/version.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/voice/engine_factory.dart';
import '../core/voice/voice_store.dart';
import 'discover_screen.dart';
import 'manga_screen.dart';
import 'reader_screen.dart';
import 'theme.dart';
import 'voice_screen.dart';

/// How much of the bottom bar the settings gear needs to itself.
///
/// The gear is pinned right while the buttons are centred, so nothing
/// stops the two overlapping on a narrow screen — on an iPhone the gear
/// sat on top of ＋ Shelf. This is an IconButton's 48pt touch target plus
/// a little air.
const double _gearRoom = 52;

/// Book cards, at their smallest — a phone in portrait.
const double cardW = 132;
const double coverW = 116;
const double coverH = 170;

/// The same cards, sized for the screen they are on.
///
/// A shelf built for a phone leaves four fifths of a ten-inch tablet
/// black, with the covers reduced to postage stamps. A library is mostly
/// its covers; on a bigger screen they should be bigger, not merely
/// further apart.
class ShelfMetrics {
  const ShelfMetrics(this.card, this.cover, this.coverHeight);

  final double card;
  final double cover;
  final double coverHeight;

  /// Title (two lines) + author + progress, under the cover.
  ///
  /// The labels do NOT scale with the screen — type stays type — so this
  /// is the cover plus a fixed allowance. Scaling it as well left a band of
  /// nothing between the author and the progress bar.
  double get row => coverHeight + 98;

  static ShelfMetrics of(double width) {
    // grow with the screen, but stop before a cover is a poster
    final scale = (width / 430).clamp(1.0, 1.9);
    return ShelfMetrics(
      cardW * scale,
      coverW * scale,
      coverH * scale,
    );
  }
}

class ShelfScreen extends StatefulWidget {
  const ShelfScreen({super.key, required this.settings, required this.library});

  final Settings settings;
  final Library library;

  @override
  State<ShelfScreen> createState() => _ShelfScreenState();
}

class _ShelfScreenState extends State<ShelfScreen>
    with WidgetsBindingObserver {
  bool _busy = false;

  /// Card sizes for the screen this is being drawn on. Set in build.
  ShelfMetrics _m = ShelfMetrics.of(430);

  GrimmicTheme get t => themeFor(widget.settings);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openOnBoot());
  }

  /// What, if anything, to open the moment the app appears.
  ///
  /// A book tapped in Files or shared from a browser wins: that is someone
  /// asking for a particular book right now. Only if there is no such book
  /// does "resume on launch" put the reader back where it left off — the
  /// two must not both push a reader, or one lands on top of the other.
  Future<void> _openOnBoot() async {
    // not waited for: the books a computer left are shelved in their own
    // time, and must not hold up the book somebody asked for
    unawaited(_collectInbox());
    if (await _collectIncoming()) return;
    if (!mounted || !widget.settings.resumeOnLaunch) return;
    final book = widget.library.currentBook();
    if (book == null) return;
    await _open(book);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // and one shared while we were already running, in the background
    if (state == AppLifecycleState.resumed) {
      _collectInbox();
      _collectIncoming();
    }
  }

  bool _emptying = false;

  /// Shelve the books that were copied into the app's folder from a
  /// computer. Nothing is opened: ten books arriving is not a request to
  /// read one of them.
  Future<void> _collectInbox() async {
    if (_emptying) return;
    _emptying = true;
    try {
      final n = await collectInbox(widget.library);
      if (n > 0 && mounted) setState(() {});
    } finally {
      _emptying = false;
    }
  }

  bool _collecting = false;

  /// Take whatever another app handed us, put it on the shelf, and open it.
  ///
  /// Opening it is the point. Someone who taps a book in Files means "read
  /// this", not "file this away where I can find it later".
  ///
  /// Answers whether it opened a reader, so the boot path knows whether
  /// resume-on-launch still has anything to do.
  Future<bool> _collectIncoming() async {
    if (_collecting || !mounted) return false;
    _collecting = true;
    try {
      final incoming = await takeIncomingBook();
      if (incoming == null || !mounted) return false;

      if (!incoming.isReadable) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not read ${incoming.name}: ${incoming.error}'),
          backgroundColor: t.panel,
        ));
        return false;
      }

      final book = await shelveIncoming(widget.library, incoming);
      if (!mounted) return false;
      if (book == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Grimmic cannot read ${incoming.name}. '
              'It opens epub, txt, markdown and cbz comics.'),
          backgroundColor: t.panel,
        ));
        return false;
      }
      setState(() {});
      await _open(book);
      return true;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not open that book: $e'),
        backgroundColor: t.panel,
      ));
      return false;
    } finally {
      _collecting = false;
    }
  }

  Future<void> _open(Book book) async {
    await Navigator.of(context).push(MaterialPageRoute(
      // A comic has pages of pictures and no sentences, so it opens in
      // the page viewer rather than the reader.
      builder: (_) => book.isManga
          ? MangaScreen(
              settings: widget.settings,
              library: widget.library,
              book: book,
            )
          : ReaderScreen(
              settings: widget.settings,
              library: widget.library,
              book: book,
            ),
    ));
    if (mounted) setState(() {}); // progress may have moved
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final shelves = lib.shelves;
    _m = ShelfMetrics.of(MediaQuery.of(context).size.width);

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Settings used to be an "Aa" up here. It is the gear at the
            // foot of the bar now, where the desktop keeps it — and where
            // a thumb is already resting.
            GrimmicHeader(title: 'Library', theme: t),
            Expanded(
              // "No books" used to mean "draw nothing but the invitation to
              // add one", which was safe while a shelf could only be made
              // by moving a book onto it. Now that a shelf can be made
              // before any book exists — the whole point of ＋ Shelf, and
              // the moment a reader is most likely to set their shelves up
              // — that branch swallowed the shelf they had just been told
              // was added.
              child: lib.books.isEmpty && !_hasOwnShelf
                  ? _empty()
                  : ListView(
                      children: [
                        for (final name in shelves)
                          if (_visible(name)) _shelfRow(name),
                        const SizedBox(height: 24),
                      ],
                    ),
            ),
            _bottomBar(),
          ],
        ),
      ),
    );
  }

  /// Which shelf carries the Discover tile.
  ///
  /// The desktop puts it on Want to Read, falling back to the last shelf
  /// if that one has been renamed away.
  String get _discoverShelf {
    final shelves = widget.library.shelves;
    if (shelves.contains('Want to Read')) return 'Want to Read';
    return shelves.isEmpty ? '' : shelves.last;
  }

  /// Has the reader made a shelf of their own, beyond the three that come
  /// with the app?
  bool get _hasOwnShelf =>
      widget.library.shelves.any((s) => !defaultShelves.contains(s));

  bool _visible(String name) {
    final entries = widget.library.booksOnShelf(name);
    // Completed stays hidden until something lands on it, as on the desktop
    if (name == 'Completed' && entries.isEmpty) return false;
    return true;
  }

  // The invitation and a cover-sized tile do not both fit a short screen —
  // a phone in landscape, or a large system font — so it scrolls.
  Widget _empty() => SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Your shelf is empty.\n\nAdd a book to begin.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: t.fgDim,
                    fontFamily: chromeFont,
                    fontSize: textSection),
              ),
              const SizedBox(height: 28),
              // Discover lives on a shelf now, and an empty library draws
              // no shelves — so the one reader with no books at all would
              // otherwise have had no way to reach the free ones. Except on
              // the kids' build, where the shelf is meant to be exactly the
              // books that were put on it.
              if (!kidsBuild) _discoverTile(),
            ],
          ),
        ),
      );

  Widget _shelfRow(String name) {
    final entries = widget.library.booksOnShelf(name);
    final ranked = widget.library.isRanked(name);
    // Discover rides at the end of a shelf, as a book does on the desktop
    final withTile = !kidsBuild && name == _discoverShelf;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onLongPress: () => _shelfActions(name),
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, gapM, gutter, gapS),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(name,
                    style: TextStyle(
                        color: t.head,
                        fontFamily: chromeFont,
                        fontSize: textSection,
                        fontWeight: FontWeight.bold)),
                const SizedBox(width: 8),
                Text('${entries.length}',
                    style: TextStyle(color: t.fgDim, fontSize: textCaption)),
              ],
            ),
          ),
        ),
        SizedBox(
          // cover + title (2 lines) + author + progress row, with slack for
          // larger system text sizes. An empty shelf takes a single line —
          // on a phone, three empty shelves must not fill the screen.
          height: entries.isEmpty && !withTile ? 26 : _m.row,
          child: entries.isEmpty && !withTile
              ? Padding(
                  padding: EdgeInsets.only(left: gutter),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    // long-press is the ONLY route to any book action, so
                    // say so somewhere
                    child: Text('empty — hold a book to move it here',
                        style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                  ),
                )
              : ListView.builder(
                  scrollDirection: Axis.horizontal,
                  // the cards start where every other screen's content
                  // starts, rather than six pixels off it
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  itemCount: entries.length + (withTile ? 1 : 0),
                  itemBuilder: (_, i) => i == entries.length
                      ? _discoverTile()
                      : _card(entries[i], ranked && i < 10 ? i + 1 : null),
                ),
        ),
      ],
    );
  }

  Widget _card(Book book, int? rank) {
    final pct = (book.progress * 100).round();
    return GestureDetector(
      onTap: () => _open(book),
      onLongPress: () => _bookActions(book),
      child: SizedBox(
        width: _m.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Stack(
              children: [
                _cover(book),
                if (rank != null)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      color: t.accent,
                      child: Text('$rank',
                          style: TextStyle(
                              color: t.accentFg,
                              fontSize: textCaption,
                              fontWeight: FontWeight.bold)),
                    ),
                  ),
                if (book.favorite)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      color: t.accent,
                      child: Text('★',
                          style: TextStyle(color: t.accentFg, fontSize: textCaption)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.fg, fontSize: textBody),
            ),
            if (book.author.isNotEmpty)
              Text(
                book.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.fgDim, fontSize: textCaption),
              ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: _m.cover - 34,
                  height: 3,
                  color: t.btnBg,
                  // A manga is read right-to-left, so its progress fills
                  // from the RIGHT. Growing leftwards-read progress to the
                  // right reads as running backwards — the bar and the
                  // pages disagreeing about which way the book goes.
                  child: FractionallySizedBox(
                    alignment: book.isManga &&
                            book.readsRtl(widget.settings.mangaRtl)
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    widthFactor: book.progress.clamp(0.0, 1.0),
                    child: Container(color: t.accent),
                  ),
                ),
                const SizedBox(width: 6),
                Text('$pct%', style: TextStyle(color: t.fgDim, fontSize: textCaption)),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// Discover, as a book on the shelf.
  ///
  /// It used to be a button in the toolbar. On the desktop there is no
  /// such button: Discover is a cover-shaped card at the end of a shelf,
  /// opened the way a book is opened. A library is a place you browse by
  /// looking at spines, and the way to find more books belongs among
  /// them, not in a row of controls.
  Widget _discoverTile() => GestureDetector(
        onTap: _openDiscover,
        child: SizedBox(
          width: _m.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: _m.cover,
                height: _m.coverHeight,
                decoration: BoxDecoration(
                  color: t.card,
                  border: Border.all(color: t.accent),
                  borderRadius: BorderRadius.circular(3),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('Discover',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: t.head,
                            fontFamily: chromeFont,
                            fontSize: textSection,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text('Free',
                        style: TextStyle(
                            color: t.accent,
                            fontFamily: chromeFont,
                            fontSize: textCaption)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text('60,000 books',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.fgDim, fontSize: textCaption)),
            ],
          ),
        ),
      );

  Widget _cover(Book book) {
    final path =
        book.cover.isEmpty ? null : File(widget.library.coverPath(book));
    if (path != null && path.existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Image.file(path,
            width: _m.cover, height: _m.coverHeight,
            fit: BoxFit.cover),
      );
    }
    // generated cover: the desktop's look — title and author on card stock
    return Container(
      width: _m.cover,
      height: _m.coverHeight,
      decoration: BoxDecoration(
        color: t.card,
        border: Border.all(color: t.line),
        borderRadius: BorderRadius.circular(3),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(book.title,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: t.head, fontFamily: chromeFont, fontSize: textBody)),
          const Spacer(),
          Text(book.author,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: t.fgDim, fontFamily: chromeFont, fontSize: textCaption)),
        ],
      ),
    );
  }

  Widget _bottomBar() => Container(
        // A Wrap is only as wide as its children, and a Column centres what
        // it does not stretch — without this the bar became a floating
        // island the width of its buttons, with the rule above it cut short
        // at both ends.
        width: double.infinity,
        decoration: BoxDecoration(
          color: t.bg,
          border: Border(top: BorderSide(color: t.line)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        // The desktop places its three buttons dead centre and hangs the
        // gear off the right edge, so the centre stays the centre however
        // wide the gear is. A Stack is that, in Flutter.
        // More buttons than a phone is wide is a real risk here — the row
        // about 750px and a phone has 360. A Row would clip whichever
        // buttons fell off the end, and a sideways-scrolling bar hides them
        // just as well: nobody expects a toolbar to scroll, and the drag
        // that would reveal them is where the system puts its back gesture.
        // Wrapping puts them on a second line instead, where they can be
        // seen. On a tablet everything still fits on one line, so the bar
        // keeps the height it had.
        // The gear used to float over the buttons in a Stack: pinned right
        // while they were centred, with nothing to stop the two meeting.
        // On an iPhone it landed on top of ＋ Shelf. In a Row it takes its
        // own space, so the buttons are laid out in what is left and the
        // two can never overlap at any text size.
        child: Row(
          children: [
            const SizedBox(width: _gearRoom),   // keeps the group centred
            Expanded(
              child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
              ElevatedButton(
              onPressed: _busy ? null : _addBook,
              style: ElevatedButton.styleFrom(
                  backgroundColor: t.accent, foregroundColor: t.accentFg),
              child: const Text('＋ Add Book'),
              ),
              OutlinedButton(
              onPressed: _busy ? null : _quickRead,
              style: OutlinedButton.styleFrom(
                  foregroundColor: t.fg, side: BorderSide(color: t.line)),
              child: const Text('Quick Read'),
              ),
              // Making a shelf used to be possible only while moving a BOOK
              // onto it — the "New shelf…" chip inside a book's sheet. So an
              // empty shelf could not be made at all, and the way to make any
              // shelf was somewhere nobody would look for it. The desktop has
              // carried a + Shelf button in this bar all along.
                OutlinedButton(
                  onPressed: _busy ? null : _newShelf,
                  style: OutlinedButton.styleFrom(
                      foregroundColor: t.fg, side: BorderSide(color: t.line)),
                  child: const Text('＋ Shelf'),
                ),
              ],
              ),
            ),
            SizedBox(
              width: _gearRoom,
              child: IconButton(
                onPressed: _showSettings,
                // The desktop draws U+2699 through Segoe UI Symbol, which
                // gives a flat outline cog. Android has no such font: it
                // substitutes the colour emoji even with the
                // text-presentation selector after it, and a silver 3-D
                // cog in a bar of flat monochrome chrome looks like a
                // mistake. This is the same drawing, as a vector.
                icon: Icon(Icons.settings_outlined, color: t.fg, size: 24),
                tooltip: 'Settings',
              ),
            ),
          ],
        ),
      );

  /// Long-press a book: favourite it, move it, rank it, or let it go.
  /// The desktop does this with drag-and-drop; a phone does it with a menu.
  void _bookActions(Book book) {
    final lib = widget.library;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          final shelf = lib.effectiveShelf(book);
          final row = lib.booksOnShelf(shelf);
          final at = row.indexWhere((x) => x.id == book.id);

          void act(void Function() f) {
            f();
            lib.save();
            setSheet(() {});
            setState(() {});
          }

          return SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(book.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: t.head,
                                  fontFamily: chromeFont,
                                  fontSize: textSection,
                                  fontWeight: FontWeight.bold)),
                        ),
                        IconButton(
                          onPressed: () async {
                            final name = await _askText('Rename book',
                                initial: book.title);
                            if (name == null || name.isEmpty) return;
                            act(() => book.title = name);
                          },
                          icon: Icon(Icons.edit, size: 17, color: t.fgDim),
                          tooltip: 'Rename',
                        ),
                      ],
                    ),
                    Text('on $shelf',
                        style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () =>
                              act(() => book.favorite = !book.favorite),
                          icon: Text(book.favorite ? '★' : '☆',
                              style: TextStyle(
                                  color: book.favorite ? t.accent : t.fg)),
                          label:
                              Text(book.favorite ? 'Favourited' : 'Favourite'),
                          style: OutlinedButton.styleFrom(
                              foregroundColor:
                                  book.favorite ? t.accent : t.fg,
                              side: BorderSide(color: t.line)),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: at <= 0
                              ? null
                              : () => act(() => lib.moveOnShelf(book, -1)),
                          icon: Icon(Icons.arrow_upward,
                              size: 19,
                              color: at <= 0 ? t.fgDim : t.fg),
                          tooltip: 'Move up',
                        ),
                        IconButton(
                          onPressed: at < 0 || at >= row.length - 1
                              ? null
                              : () => act(() => lib.moveOnShelf(book, 1)),
                          icon: Icon(Icons.arrow_downward,
                              size: 19,
                              color: at >= row.length - 1 ? t.fgDim : t.fg),
                          tooltip: 'Move down',
                        ),
                        const Spacer(),
                        Text(at >= 0 ? '#${at + 1}' : '',
                            style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                      ],
                    ),
                    const Divider(height: 22),
                    Text('Move to',
                        style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                    // Which way a comic runs, per book. The setting used to
                    // be one switch for the shelf, so turning Waldo the
                    // right way round turned every manga the wrong way.
                    if (book.isManga && !kidsBuild) ...[
                      const SizedBox(height: 10),
                      Text('Reads',
                          style: TextStyle(
                              color: t.fgDim, fontSize: textCaption)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final (label, value) in [
                            ('Left to right', false),
                            ('Right to left (manga)', true),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: book.rtl == value,
                              selectedColor: t.accent,
                              backgroundColor: t.btnBg,
                              labelStyle: TextStyle(
                                  fontSize: textCaption,
                                  color: book.rtl == value
                                      ? t.accentFg
                                      : t.fg),
                              onSelected: (_) =>
                                  act(() => book.rtl = value),
                            ),
                          ChoiceChip(
                            label: const Text('Automatic'),
                            selected: book.rtl == null,
                            selectedColor: t.accent,
                            backgroundColor: t.btnBg,
                            labelStyle: TextStyle(
                                fontSize: textCaption,
                                color: book.rtl == null
                                    ? t.accentFg
                                    : t.fg),
                            onSelected: (_) => act(() => book.rtl = null),
                          ),
                          // NOTE: book.spreadOffset is carried in the model
                          // so it stays in step with the desktop's library
                          // format, but there is deliberately no control
                          // for it here yet — this reader shows one page at
                          // a time, so a shift-the-spread button would be a
                          // switch wired to nothing.
                        ],
                      ),
                      const SizedBox(height: 4),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final name in lib.shelves)
                          ChoiceChip(
                            label: Text(name),
                            selected: shelf == name,
                            selectedColor: t.accent,
                            backgroundColor: t.btnBg,
                            labelStyle: TextStyle(
                                fontSize: textCaption,
                                color: shelf == name ? t.accentFg : t.fg),
                            onSelected: (_) =>
                                act(() => lib.setBookShelf(book, name)),
                          ),
                        // back to being sorted by how recently it was read
                        ChoiceChip(
                          label: const Text('Automatic'),
                          selected: book.shelf.isEmpty,
                          selectedColor: t.accent,
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(
                              fontSize: textCaption,
                              color: book.shelf.isEmpty ? t.accentFg : t.fg),
                          onSelected: (_) =>
                              act(() => lib.setBookShelf(book, '')),
                        ),
                        ActionChip(
                          label: const Text('New shelf…'),
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(fontSize: textCaption, color: t.fg),
                          onPressed: () async {
                            final name = await _askShelfName();
                            if (name == null || name.isEmpty) return;
                            act(() =>
                                lib.setBookShelf(book, lib.addShelf(name)));
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: () => act(() => lib.setRanked(
                              shelf, !lib.isRanked(shelf))),
                          icon: Icon(
                              lib.isRanked(shelf)
                                  ? Icons.format_list_numbered
                                  : Icons.format_list_bulleted,
                              size: 18,
                              color: t.fg),
                          label: Text(
                              lib.isRanked(shelf)
                                  ? 'Numbered shelf'
                                  : 'Number this shelf',
                              style: TextStyle(color: t.fg, fontSize: textCaption)),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () async {
                            final ok = await _confirmRemove(book);
                            if (!ok) return;
                            await lib.removeBook(book);
                            if (sheetCtx.mounted) {
                              Navigator.of(sheetCtx).pop();
                            }
                            if (mounted) setState(() {});
                          },
                          icon: Icon(Icons.delete_outline,
                              size: 18, color: t.fgDim),
                          label: Text('Remove',
                              style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Long-press a shelf's own name: rename it, move it, number it, remove it.
  void _shelfActions(String name) {
    final lib = widget.library;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          void act(void Function() f) {
            f();
            lib.save();
            setSheet(() {});
            setState(() {});
          }

          final at = lib.shelves.indexOf(name);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style: TextStyle(
                          color: t.head,
                          fontFamily: chromeFont,
                          fontSize: textSection,
                          fontWeight: FontWeight.bold)),
                  Text('${lib.booksOnShelf(name).length} books',
                      style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                  const SizedBox(height: 10),
                  Row(children: [
                    IconButton(
                      onPressed: at <= 0
                          ? null
                          : () => act(() => lib.moveShelf(name, -1)),
                      icon: Icon(Icons.arrow_upward,
                          size: 19, color: at <= 0 ? t.fgDim : t.fg),
                      tooltip: 'Move shelf up',
                    ),
                    IconButton(
                      onPressed: at >= lib.shelves.length - 1
                          ? null
                          : () => act(() => lib.moveShelf(name, 1)),
                      icon: Icon(Icons.arrow_downward,
                          size: 19,
                          color: at >= lib.shelves.length - 1
                              ? t.fgDim
                              : t.fg),
                      tooltip: 'Move shelf down',
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () => act(
                          () => lib.setRanked(name, !lib.isRanked(name))),
                      icon: Icon(
                          lib.isRanked(name)
                              ? Icons.format_list_numbered
                              : Icons.format_list_bulleted,
                          size: 18,
                          color: lib.isRanked(name) ? t.accent : t.fg),
                      label: Text('Numbered',
                          style: TextStyle(
                              color: lib.isRanked(name) ? t.accent : t.fg,
                              fontSize: textCaption)),
                    ),
                  ]),
                  const Divider(height: 18),
                  Row(children: [
                    TextButton.icon(
                      onPressed: () async {
                        final fresh =
                            await _askText('Rename shelf', initial: name);
                        if (fresh == null || fresh.isEmpty) return;
                        act(() => lib.renameShelf(name, fresh));
                        if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                      },
                      icon: Icon(Icons.edit, size: 18, color: t.fg),
                      label: Text('Rename',
                          style: TextStyle(color: t.fg, fontSize: textCaption)),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      // the books survive; they fall back to automatic
                      onPressed: lib.shelves.length <= 1
                          ? null
                          : () {
                              act(() => lib.removeShelf(name));
                              if (sheetCtx.mounted) {
                                Navigator.of(sheetCtx).pop();
                              }
                            },
                      icon: Icon(Icons.delete_outline,
                          size: 18, color: t.fgDim),
                      label: Text('Remove shelf',
                          style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                    ),
                  ]),
                  Text('Removing a shelf keeps its books — they go back to '
                      'being sorted automatically.',
                      style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Theme and typeface, without needing a book open.
  void _showSettings() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) {
          void change(void Function(Settings s) f) {
            widget.settings.update(f);
            setSheet(() {});
            setState(() {});
          }

          return SafeArea(
            // twelve typeface chips do not fit a bottom sheet on a phone
            child: SingleChildScrollView(
              child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Appearance',
                      style: TextStyle(color: t.head, fontSize: textSection)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final name in themeOrder)
                        ChoiceChip(
                          label: Text(themes[name]!.label),
                          selected: widget.settings.theme == name,
                          selectedColor: t.accent,
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(
                              color: widget.settings.theme == name
                                  ? t.accentFg
                                  : t.fg),
                          onSelected: (_) => change((s) => s.theme = name),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.record_voice_over,
                        color: t.fg, size: 20),
                    title: Text('Reading voice',
                        style: TextStyle(color: t.fg, fontSize: textBody)),
                    subtitle: Text(
                        widget.settings.voice.isEmpty
                            ? 'The system voice'
                            : widget.settings.voice,
                        style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                    trailing:
                        Icon(Icons.chevron_right, color: t.fgDim, size: 20),
                    onTap: () async {
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      final catalogue = await loadVoiceCatalogue();
                      if (!mounted) return;
                      await navigator.push(MaterialPageRoute(
                        builder: (_) => VoiceScreen(
                          settings: widget.settings,
                          catalogue: catalogue,
                          store: VoiceStore(widget.library.root),
                        ),
                      ));
                      if (mounted) setState(() {});
                    },
                  ),
                  const Divider(height: 20),
                  Text('Reading typeface',
                      style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final name in readingFonts)
                        Builder(builder: (_) {
                          final chosen =
                              resolveReadingFont(widget.settings.font) ==
                                  resolveReadingFont(name);
                          return ChoiceChip(
                            label: Text(name,
                                style: TextStyle(
                                  fontFamily: resolveReadingFont(name),
                                  fontSize: textBody,
                                  color: chosen ? t.accentFg : t.fg,
                                )),
                            selected: chosen,
                            selectedColor: t.accent,
                            backgroundColor: t.btnBg,
                            onSelected: (_) => change((s) => s.font = name),
                          );
                        }),
                    ],
                  ),
                  const Divider(height: 20),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    activeThumbColor: t.accent,
                    value: widget.settings.resumeOnLaunch,
                    onChanged: (v) => change((s) => s.resumeOnLaunch = v),
                    title: Text('Resume on launch',
                        style: TextStyle(color: t.fg, fontSize: textBody)),
                    subtitle: Text(
                        'Open the last book straight away, '
                        'instead of the Library',
                        style:
                            TextStyle(color: t.fgDim, fontSize: textCaption)),
                  ),
                  // The build, last and quietest. It exists to be compared
                  // against the desktop's — the same string in both means
                  // the same build — so it has to be readable when looked
                  // for and invisible otherwise.
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      versionLine,
                      style: TextStyle(
                          color: Color.lerp(t.fgDim, t.panel, 0.62),
                          fontSize: textCaption),
                    ),
                  ),
                ],
              ),
            ),
            ),
          );
        },
      ),
    );
  }

  /// Make a shelf with nothing on it yet.
  ///
  /// addShelf returns the name it actually settled on — a duplicate keeps
  /// the existing shelf rather than making a second one with the same name —
  /// so the message says which shelf you are now looking at.
  Future<void> _newShelf() async {
    final name = await _askShelfName();
    if (name == null || name.trim().isEmpty) return;
    final made = widget.library.addShelf(name.trim());
    await widget.library.save();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('“$made” added'),
      duration: const Duration(seconds: 2),
      backgroundColor: t.panel,
    ));
  }

  /// Read something that is not a book yet.
  ///
  /// The desktop opens its reader with an empty page you paste into. This
  /// reader is always reading a BOOK, so the paste becomes one: the text is
  /// filed like anything else, which means it gets a place, a progress bar
  /// and a voice, and it is still there tomorrow.
  ///
  /// Pre-filled from the clipboard, because "quick" should mean one tap
  /// when you have already copied the thing you want read to you.
  Future<void> _quickRead() async {
    final text = await _askLongText('Quick Read',
        hint: 'Paste or type anything to read');
    if (text == null || text.trim().isEmpty) return;

    setState(() => _busy = true);
    try {
      // the first line names it, as a title page would. Cut by CHARACTERS,
      // not by code units — substring(0, 60) can land inside an emoji and
      // leave half of one behind, and half a character is a title that
      // library.json can carry but the desktop's writer cannot save.
      final first = text.trim().split('\n').first.trim();
      final title = first.isEmpty
          ? 'Quick Read'
          : (first.characters.length > 60
              ? '${first.characters.take(60)}…'
              : first);
      final bytes = utf8.encode(text);
      final book = await widget.library.addBookBytes(
        bytes,
        ext: '.txt',
        title: title,
        // A book's source is how it is recognised if it is removed and
        // comes back: the library remembers where you were under
        // `basename(source)|length`. A constant here would make every
        // quick read the same book to that machinery, so removing one and
        // pasting an unrelated passage of the same byte length would hand
        // the new one the old one's place and bookmarks. The passage's own
        // digest is the only thing that identifies it — and the prefix is
        // what marks it as not a book at all.
        source: '${Library.quickReadSource}${_digest(bytes)}',
      );
      await widget.library.save();
      if (!mounted) return;
      setState(() => _busy = false);
      await _open(book);

      // and it is over. On the desktop a quick read is never written down
      // in the first place — you close it and there is nothing left. This
      // one had to exist as a Book for the reader to open it, so closing
      // the reader is where it stops existing: no card, no shelf, no
      // Completed, nothing counted, nothing to resume into tomorrow.
      await widget.library.removeBook(book, remember: false);
      await widget.library.save();
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not start that: $e'),
        backgroundColor: t.panel,
      ));
    }
  }

  /// A short stable fingerprint of a passage (FNV-1a, 64-bit, hex).
  ///
  /// Stable is the whole point: it is written into library.json and has to
  /// mean the same thing at the next launch and the next release, so
  /// hashCode — which Dart does not promise to keep across runs — will not
  /// do.
  String _digest(List<int> bytes) {
    var h = 0xcbf29ce484222325;
    for (final b in bytes) {
      h ^= b;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toRadixString(16).padLeft(16, '0');
  }

  /// A prompt with room for a passage, not a name.
  ///
  /// The clipboard is read AFTER the prompt is up, not before it. Asking
  /// the platform for the clipboard and waiting on the answer means a tap
  /// that shows nothing at all until it comes back — and on a platform
  /// where it never comes back, a button that does nothing at all.
  Future<String?> _askLongText(String title, {String hint = ''}) {
    final c = TextEditingController();
    Clipboard.getData(Clipboard.kTextPlain).then((clip) {
      final t = clip?.text ?? '';
      // never overwrite what someone has started typing
      if (t.isNotEmpty && c.text.isEmpty) {
        c.value = TextEditingValue(
          text: t,
          selection: TextSelection.collapsed(offset: t.length),
        );
      }
    }).catchError((_) {}); // no clipboard is not a failure worth reporting
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.panel,
        title: Text(title, style: TextStyle(color: t.head)),
        // The keyboard is up the whole time this dialog exists — the field
        // takes focus by itself — and a dialog gives back whatever height
        // the keyboard takes. Left to divide up what remains, the field
        // shrinks below a single line on a short screen or at a large
        // system font: you paste, and cannot see a word of what went in.
        // Scrolling the dialog lets the field keep its four lines and move
        // out of the keyboard's way instead of being crushed by it.
        scrollable: true,
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLines: 10,
            minLines: 4,
            keyboardType: TextInputType.multiline,
            style: TextStyle(color: t.fg),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: t.fgDim),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: t.fgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(c.text),
            child: Text('Read', style: TextStyle(color: t.accent)),
          ),
        ],
      ),
    );
  }

  Future<String?> _askShelfName() => _askText('New shelf');

  Future<String?> _askText(String title, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.panel,
        title: Text(title, style: TextStyle(color: t.head)),
        content: TextField(
          controller: c,
          autofocus: true,
          style: TextStyle(color: t.fg),
          decoration: InputDecoration(
            hintText: 'Name',
            hintStyle: TextStyle(color: t.fgDim),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: t.fgDim)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(c.text.trim()),
            child: Text('Save', style: TextStyle(color: t.accent)),
          ),
        ],
      ),
    );
  }

  /// Removing deletes the file — always ask, and say what is lost.
  Future<bool> _confirmRemove(Book book) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.panel,
        title: Text('Remove this book?', style: TextStyle(color: t.head)),
        content: Text(
          '“${book.title}” leaves the library, along with its bookmarks '
          'and notes. You can add it again later.',
          style: TextStyle(color: t.fgDim),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Keep', style: TextStyle(color: t.fg)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Remove', style: TextStyle(color: t.accent)),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _openDiscover() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DiscoverScreen(
          settings: widget.settings, library: widget.library),
    ));
    if (mounted) setState(() {}); // a download may have added a book
  }

  /// Add a book from the phone's own storage.
  Future<void> _addBook() async {
    setState(() => _busy = true);
    try {
      // Asking Android to filter by extension greys out anything it has
      // no mime type for — and it has none for .cbz, so every comic on
      // the tablet was shown but unselectable. So take anything, and
      // judge it here, where the list of what Grimmic reads actually
      // lives.
      final picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.any,
      );
      if (picked != null) {
        var added = 0, skipped = 0, wrongKind = 0;
        for (final f in picked.files) {
          final path = f.path;
          if (path == null) continue;
          if (!readableExtensions.contains(p.extension(path).toLowerCase())) {
            wrongKind++;
            continue;
          }
          if (widget.library.alreadyHave(File(path))) {
            skipped++;
            continue;
          }
          await widget.library.addBook(File(path));
          added++;
        }
        if (mounted && (skipped > 0 || wrongKind > 0)) {
          final parts = <String>[
            if (added > 0) 'Added $added',
            if (skipped > 0) '$skipped already on your shelf',
            if (wrongKind > 0)
              '$wrongKind Grimmic cannot read — it opens epub, txt, '
                  'markdown and cbz comics',
          ];
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(parts.join(' — ')),
            backgroundColor: t.panel,
          ));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Could not add that file: $e'),
              backgroundColor: t.panel),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
