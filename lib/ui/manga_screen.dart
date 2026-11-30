/// The manga reader: pages of pictures, turned by tap or swipe.
///
/// This is deliberately NOT the text reader with the words switched off.
/// A volume of manga has no sentences, so voice, follow-highlight, font
/// and margins have nothing to act on; carrying that bar over would be
/// eight dead buttons. What a comic reader actually needs is the page
/// filling the screen, a way to turn it without thinking, somewhere to
/// zoom on small lettering, and the page number when they go looking.
///
/// Manga reads right-to-left, so page one sits on the RIGHT and a tap on
/// the left edge advances. Western comics do the reverse, which is why
/// the direction is a setting and is shown in the bar rather than
/// guessed at.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/spread.dart';

import '../core/build_flags.dart';
import '../core/manga.dart';
import '../core/settings.dart';
import '../core/store.dart';
import 'theme.dart';

class MangaScreen extends StatefulWidget {
  const MangaScreen({
    super.key,
    required this.settings,
    required this.library,
    required this.book,
  });

  final Settings settings;
  final Library library;
  final Book book;

  @override
  State<MangaScreen> createState() => _MangaScreenState();
}

class _MangaScreenState extends State<MangaScreen> {
  MangaBook? _volume;
  String _failed = '';
  late PageController _pages;
  int _page = 0;
  bool _chrome = true;

  /// Whether the PageView currently in the tree is paging over SPREADS or
  /// over single pages. The two number their items differently, so when it
  /// changes the controller has to be rebuilt on the new numbering or the
  /// reader lands somewhere they never asked for.
  bool _paired = false;
  Timer? _hide;
  Timer? _save;

  GrimmicTheme get t => themeFor(widget.settings);
  /// Which way THIS book runs.
  ///
  /// Right-to-left is the manga default, and it used to be one switch for
  /// the whole shelf — so turning Where's Waldo the right way round turned
  /// every One Piece volume the wrong way. The book carries its own answer
  /// now; the setting is only the default for one that has never been told.
  ///
  /// The kids' build is the exception: its shelf is all Western picture
  /// books, so it is forced left-to-right and offers no switch, which a
  /// child cannot then flip into the wrong one by accident.
  bool get _rtl => kidsBuild
      ? false
      : widget.book.readsRtl(widget.settings.mangaRtl);

  /// Where this book pairs from: 0, or 1 when it opens on a lone cover.
  int get _offset => widget.book.spreadOffset;

  /// Two pages at once, if the reader asked for it and there is room.
  bool _pairing(Size box) =>
      widget.settings.mangaSpread && fitsSpread(box.width, box.height);

  /// The item index for [page] under the current numbering.
  int _itemFor(int page, bool paired, int total) =>
      paired ? spreadOf(page, _offset, total) : page;

  /// The page a given item starts on — the reading position.
  int _pageFor(int item, bool paired, int total) =>
      paired ? firstPageOf(item, _offset, total) : item;

  /// Rebuild the controller when the numbering changes under it.
  ///
  /// Turning spreads on, or turning the tablet, changes what an index
  /// means. Reading the position out first and putting it back on the new
  /// numbering is what keeps the reader on the same page through it — the
  /// same rule the text reader learned the hard way with rotation.
  void _renumber(bool paired, int total) {
    if (paired == _paired) return;
    _paired = paired;
    final want = _itemFor(_page, paired, total);
    final old = _pages;
    _pages = PageController(initialPage: want);
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void initState() {
    super.initState();
    _page = widget.book.position.clamp(0, 1 << 30);
    _pages = PageController(initialPage: _page);
    _load();
    // The chrome is up on arrival so the way out is obvious, then gets
    // out of the way of the page. Five seconds, not three: on the tablet
    // three was gone before a hand could reach the bar, and the tap that
    // was meant for it turned the page instead.
    _hide = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _chrome = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    _save?.cancel();
    _saveNow();
    _volume?.close();
    _pages.dispose();
    super.dispose();
  }

  void _load() {
    try {
      final v = MangaBook.open(widget.library.bookPath(widget.book));
      if (v.isEmpty) {
        v.close();
        setState(() => _failed = 'There are no pages in this file.');
        return;
      }
      // A volume re-added after being read can hold a position past its
      // own end; clamp before anything tries to draw it.
      if (_page >= v.length) _page = v.length - 1;
      if (widget.book.total != v.length) widget.book.total = v.length;
      // A high-water mark from a longer edition of the same volume would
      // read as 100% against the new page count — and file a barely-read
      // comic under Completed.
      if (widget.book.furthest > v.length - 1) {
        widget.book.furthest = v.length - 1;
      }
      v.warm(_page);
      setState(() => _volume = v);
      // The controller was built before the page count was known.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients && _pages.page?.round() != _page) {
          _pages.jumpToPage(_page);
        }
      });
    } catch (e) {
      setState(() => _failed = 'This file could not be opened as a comic.');
      debugPrint('manga: $e');
    }
  }

  void _onPage(int item) {
    final total = _volume?.length ?? 0;
    final i = _pageFor(item, _paired, total);
    setState(() => _page = i);
    _volume?.warm(i);
    final b = widget.book;
    b.position = i;
    if (i > b.furthest) {
      // Reading on carries your bookmark with you — it is your place, not
      // a pin you drop once and leave behind.
      b.furthest = i;
      _syncMark();
    }
    // Turning pages quickly should not write the library once per turn.
    _save?.cancel();
    _save = Timer(const Duration(seconds: 2), _saveNow);
  }

  void _saveNow() {
    final b = widget.book;
    b.lastReadTs = DateTime.now().millisecondsSinceEpoch / 1000;
    widget.library.maybeAutocomplete(b);
    unawaited(widget.library.save());
  }

  void _turn(int by) {
    final v = _volume;
    if (v == null) return;
    // A tap turns what is on screen: one page, or one SPREAD. Moving a
    // single page while two are shown would slide the book half a step and
    // re-pair every drawing against its wrong neighbour.
    final last = (_paired ? spreadCount(v.length, _offset) : v.length) - 1;
    final from = _itemFor(_page, _paired, v.length);
    final to = (from + by).clamp(0, last);
    if (to == from) return;
    _pages.animateToPage(to,
        duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }

  /// Turn spreads on or off.
  void _toggleSpread() {
    widget.settings.update((s) => s.mangaSpread = !s.mangaSpread);
    setState(() {});
    _say(widget.settings.mangaSpread
        ? 'Two pages at a time'
        : 'One page at a time');
  }

  /// Nudge where the pairing starts.
  ///
  /// Whether a book opens on a lone cover or straight into a spread is not
  /// something the file says — it is how the book was printed. If every
  /// drawing is split down the middle, this is the fix, and it is per book
  /// because the shelf is a mixture.
  void _shiftSpread() {
    final b = widget.book;
    b.spreadOffset = b.spreadOffset == 0 ? 1 : 0;
    widget.library.save();
    final v = _volume;
    _paired = !_paired; // force _renumber to rebuild on the new pairing
    if (v != null) _renumber(!_paired, v.length);
    setState(() {});
    _say(b.spreadOffset == 1
        ? 'Starting with a single cover page'
        : 'Pairing from the first page');
  }

  void _showChrome() {
    _hide?.cancel();
    setState(() => _chrome = true);
    _hide = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _chrome = false);
    });
  }

  /// A tap near an edge turns; anywhere else shows the bar.
  void _tapAt(Offset pos, Size size) {
    final edge = size.width * 0.3;
    if (pos.dx < edge) {
      _turn(_rtl ? 1 : -1);
    } else if (pos.dx > size.width - edge) {
      _turn(_rtl ? -1 : 1);
    } else {
      if (_chrome) {
        _hide?.cancel();
        setState(() => _chrome = false);
      } else {
        _showChrome();
      }
    }
  }

  Future<void> _jumpTo() async {
    final v = _volume;
    if (v == null) return;
    _hide?.cancel();
    var want = _page;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => StatefulBuilder(
        builder: (_, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Page ${want + 1} of ${v.length}',
                  style: TextStyle(
                      color: t.head,
                      fontSize: 18,
                      fontFamily: chromeFont,
                      fontWeight: FontWeight.w600)),
              // Mirrored for manga: page one belongs on the RIGHT, where
              // the volume starts. Unmirrored, dragging towards the pages
              // you have read moves the thumb away from them.
              Directionality(
                textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
                child: Slider(
                  value: want.toDouble(),
                  min: 0,
                  max: (v.length - 1).toDouble(),
                  activeColor: t.accent,
                  onChanged: (x) => set(() => want = x.round()),
                ),
              ),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('Cancel', style: TextStyle(color: t.fgDim)),
                ),
                TextButton(
                  onPressed: () {
                    _pages.jumpToPage(want);
                    Navigator.of(context).pop();
                  },
                  child: Text('Go', style: TextStyle(color: t.accent)),
                ),
              ]),
              // Where your place is, so a bookmark is somewhere you can
              // get back to and not just a state the ribbon is in.
              ..._placeRow(),
            ]),
          ),
        ),
      ),
    );
    if (mounted) _showChrome();
  }

  /// The one place this volume is marked at, offered as somewhere to go.
  ///
  /// There is no list, because there is only ever one bookmark: it IS your
  /// place in the book. Reading on carries it forward with you.
  List<Widget> _placeRow() {
    if (_markedPage == _page) return const [];
    return [
      Divider(color: t.line, height: 24),
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.bookmark, color: t.accent, size: 20),
        title: Text('Your place — page ${_markedPage + 1}',
            style: TextStyle(color: t.fg, fontFamily: chromeFont)),
        onTap: () {
          _pages.jumpToPage(
              _markedPage.clamp(0, (_volume?.length ?? 1) - 1));
          Navigator.of(context).pop();
        },
      ),
    ];
  }

  /// The page this volume is marked at.
  ///
  /// A comic has ONE bookmark, and it is your place in the book — the same
  /// thing the marker is in the text reader, not a list of sticky notes.
  /// It lives on [Book.furthest], so reading on carries it with you.
  int get _markedPage => widget.book.furthest;

  /// True when the page on screen is the marked one.
  bool get _bookmarked => _markedPage == _page;

  /// Keep the stored mark on the same page as the marker.
  ///
  /// The mark is written down as a single Bookmark so the rest of the app
  /// — the shelf, the desktop — can see it, but there is never more than
  /// one, and it is always wherever your place is.
  void _syncMark() {
    final b = widget.book;
    final marks = widget.library.marksFor(b.id);
    if (marks.length == 1 && marks.first.idx == b.furthest) return;
    for (final m in List.of(marks)) {
      widget.library.removeBookmark(b.id, m);
    }
    widget.library.addBookmark(
      b.id,
      Bookmark(
        idx: b.furthest,
        preview: 'Page ${b.furthest + 1}',
        ts: DateTime.now().millisecondsSinceEpoch / 1000,
      ),
    );
  }

  /// Put your place on the page you are looking at.
  ///
  /// Reading forward moves the marker on its own; this is for deciding
  /// that HERE is where you are — including going back to an earlier page,
  /// which asks first, because it gives up the furthest point you reached.
  Future<void> _setBookmark() async {
    final b = widget.book;
    if (_page == b.furthest) {
      unawaited(HapticFeedback.mediumImpact());
      _showChrome();
      _say('Your place is already on page ${_page + 1}');
      return;
    }
    if (_page < b.furthest) {
      final back = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: t.panel,
          title: Text('Move your place back?',
              style: TextStyle(color: t.head, fontFamily: chromeFont)),
          content: Text(
            'You have read to page ${b.furthest + 1}. Marking page '
            '${_page + 1} moves your place back there.',
            style: TextStyle(color: t.fg),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text('Cancel', style: TextStyle(color: t.fgDim)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text('Move it', style: TextStyle(color: t.accent)),
            ),
          ],
        ),
      );
      if (back != true) return;
    }
    b.furthest = _page;
    _syncMark();
    unawaited(HapticFeedback.mediumImpact());
    await widget.library.save();
    if (!mounted) return;
    setState(() {});
    _showChrome();      // so the filled ribbon is visible straight away
    _say('Your place is now page ${_page + 1}');
  }

  void _say(String words) {
    // Setting a mark twice in a row should say what just happened, not
    // queue up behind what happened a moment ago.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        backgroundColor: t.panel,
        content: Text(words, style: TextStyle(color: t.fg)),
      ));
  }

  void _flipDirection() {
    // remembered for THIS book, not for the shelf
    setState(() => widget.book.rtl = !_rtl);
    unawaited(widget.library.save());
    // The PageView is rebuilt reversed, so the same page index lands in a
    // different place; put the reader back on the page they were on.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients) _pages.jumpToPage(_page);
    });
    _showChrome();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 2),
      backgroundColor: t.panel,
      content: Text(
        _rtl ? 'Right to left, like manga' : 'Left to right, like a comic',
        style: TextStyle(color: t.fg),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final v = _volume;
    return Scaffold(
      // Pages are printed to their own edges; a pale app background around
      // them glares in a dark room and fights the art.
      backgroundColor: Colors.black,
      body: _failed.isNotEmpty
          ? _problem()
          : v == null
              ? Center(child: CircularProgressIndicator(color: t.accent))
              : Stack(children: [
                  _reader(v),
                  if (_chrome) _topBar(),
                  if (_chrome) _bottomBar(v),
                  // ALWAYS on screen, both of them. They used to live in the
                  // bar, which hides itself after a few seconds — and the
                  // corners they sat in are inside the "turn the page" zone,
                  // so reaching for either one turned pages instead.
                  _backButton(),
                  _markButton(),
                ]),
    );
  }

  Widget _problem() => SafeArea(
        child: Stack(children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(_failed,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: t.fg, fontSize: 17, fontFamily: chromeFont)),
            ),
          ),
          Align(
            alignment: Alignment.topLeft,
            child: IconButton(
              icon: Icon(Icons.chevron_left, color: t.fg),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ]),
      );

  Widget _reader(MangaBook v) => LayoutBuilder(
        builder: (context, box) {
          final paired = _pairing(Size(box.maxWidth, box.maxHeight));
          _renumber(paired, v.length);
          return GestureDetector(
          // Taps turn pages; the PageView still gets the drags, because a
          // tap and a horizontal drag are different gestures.
          behavior: HitTestBehavior.translucent,
          onTapUp: (d) =>
              _tapAt(d.localPosition, Size(box.maxWidth, box.maxHeight)),
          // Press and hold marks the page, the same gesture that marks a
          // sentence in the text reader.
          onLongPress: _setBookmark,
          child: PageView.builder(
            // Keyed on the numbering: when it changes the old PageView and
            // its controller go, rather than being reused against indices
            // that now mean something else.
            key: ValueKey(paired),
            controller: _pages,
            reverse: _rtl,
            itemCount:
                paired ? spreadCount(v.length, _offset) : v.length,
            onPageChanged: _onPage,
            itemBuilder: (_, item) {
              final pages = paired
                  ? pagesInSpread(item, _offset, v.length)
                  : [item];
              if (pages.isEmpty) return const SizedBox.shrink();
              // reverse turns the PAGING around; within a spread the sides
              // have to be swapped too, or manga pairs read outward from
              // the gutter instead of across it
              final order = laidOut(pages, rtl: _rtl);
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final i in order)
                    Expanded(child: _pageOrExcuse(v, i)),
                ],
              );
            },
          ),
          );
        },
      );

  Widget _pageOrExcuse(MangaBook v, int i) {
    final bytes = v.page(i);
    if (bytes == null) {
      return Center(
        child: Text('Page ${i + 1} could not be read',
            style: TextStyle(color: t.fgDim, fontFamily: chromeFont)),
      );
    }
    return _Page(bytes: bytes);
  }

  /// The two controls that stay put: the way back, and the ribbon.
  ///
  /// Both keep their own dark disc when the bars are gone, because a comic
  /// page is often white at the corners and a white glyph on white paper
  /// cannot be seen. The disc fades out under the bars, which bring their
  /// own background.
  Widget _corner({
    required Alignment where,
    required Widget icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) =>
      SafeArea(
        child: Align(
          alignment: where,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Material(
              color: Colors.black.withValues(alpha: _chrome ? 0.0 : 0.45),
              shape: const CircleBorder(),
              child: IconButton(
                icon: icon,
                tooltip: tooltip,
                onPressed: onPressed,
              ),
            ),
          ),
        ),
      );

  Widget _backButton() => _corner(
        where: Alignment.topLeft,
        icon: const Icon(Icons.chevron_left, color: Colors.white),
        tooltip: 'Back to your shelf',
        onPressed: () => Navigator.of(context).pop(),
      );

  Widget _markButton() => _corner(
        where: Alignment.topRight,
        icon: Icon(
          _bookmarked ? Icons.bookmark : Icons.bookmark_border,
          color: _bookmarked ? t.accent : Colors.white,
        ),
        tooltip:
            _bookmarked ? 'Remove this page\'s bookmark' : 'Bookmark this page',
        onPressed: _setBookmark,
      );

  Widget _topBar() => Align(
        alignment: Alignment.topCenter,
        child: Container(
          color: Colors.black.withValues(alpha: 0.72),
          child: SafeArea(
            bottom: false,
            child: Row(children: [
              // room for the always-there back button, which is drawn over
              // this bar rather than inside it
              const SizedBox(width: 52),
              Expanded(
                child: Text(
                  widget.book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontFamily: chromeFont,
                      fontSize: 16),
                ),
              ),
              // and room for the ribbon, which is likewise drawn over this
              // bar rather than inside it
              const SizedBox(width: 52),
            ]),
          ),
        ),
      );

  Widget _bottomBar(MangaBook v) => Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          color: Colors.black.withValues(alpha: 0.72),
          child: SafeArea(
            top: false,
            child: Row(children: [
              IconButton(
                icon: const Icon(Icons.grid_view, color: Colors.white),
                tooltip: 'Go to a page',
                onPressed: _jumpTo,
              ),
              Expanded(
                child: GestureDetector(
                  onTap: _jumpTo,
                  child: Text(
                    '${_page + 1} / ${v.length}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontFamily: chromeFont,
                        fontSize: 15),
                  ),
                ),
              ),
              // Spreads are offered on every build, kids' included: a
              // picture book is DRAWN across the fold, so two pages at once
              // is what it was made for. Only the direction switch is held
              // back from a child, not this.
              if (fitsSpread(MediaQuery.of(context).size.width,
                  MediaQuery.of(context).size.height)) ...[
                IconButton(
                  icon: Icon(
                      widget.settings.mangaSpread
                          ? Icons.import_contacts
                          : Icons.chrome_reader_mode_outlined,
                      color: Colors.white),
                  tooltip: widget.settings.mangaSpread
                      ? 'Showing two pages'
                      : 'Showing one page',
                  onPressed: _toggleSpread,
                ),
                if (widget.settings.mangaSpread)
                  IconButton(
                    icon: const Icon(Icons.swap_horiz, color: Colors.white),
                    tooltip: 'Shift which pages pair up',
                    onPressed: _shiftSpread,
                  ),
              ],
              if (!kidsBuild)
                IconButton(
                  icon: Icon(
                      _rtl ? Icons.arrow_back : Icons.arrow_forward,
                      color: Colors.white),
                  tooltip:
                      _rtl ? 'Reading right to left' : 'Reading left to right',
                  onPressed: _flipDirection,
                ),
            ]),
          ),
        ),
      );
}

/// One page: fitted to the screen, and zoomable for small lettering.
class _Page extends StatefulWidget {
  const _Page({required this.bytes});
  final Uint8List bytes;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final _zoom = TransformationController();
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_onZoom);
  }

  void _onZoom() {
    final now = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (now != _zoomed) setState(() => _zoomed = now);
  }

  @override
  void dispose() {
    _zoom.removeListener(_onZoom);
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InteractiveViewer(
        transformationController: _zoom,
        minScale: 1,
        maxScale: 5,
        // A fitted page has nothing to pan, but an InteractiveViewer that
        // is willing to pan still CLAIMS the horizontal drag — which is
        // the gesture that turns the page. So panning only wakes up once
        // there is something to move around.
        panEnabled: _zoomed,
        child: Image.memory(
          widget.bytes,
          fit: BoxFit.contain,
          width: double.infinity,
          height: double.infinity,
          // The bytes come from the volume's own cache, so the same page
          // is the same object and Flutter reuses the decoded image
          // rather than decoding it again on every rebuild.
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => const Center(
            child: Icon(Icons.broken_image_outlined, color: Colors.white24),
          ),
        ),
      );
}
