/// Discover — genre rows and search over Project Gutenberg, downloading
/// straight onto the phone.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/catalog.dart';
import '../core/catalog_seed.dart';
import '../core/settings.dart';
import '../core/store.dart';
import 'az_screen.dart';
import 'theme.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.settings,
    required this.library,
    this.catalog,
  });

  final Settings settings;
  final Library library;
  final Catalog? catalog;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  late final Catalog _catalog = widget.catalog ?? Catalog();
  final _search = TextEditingController();
  final Map<String, List<CatalogEntry>> _rows = {};

  /// The most downloaded hundred, kept apart from the genre rows because
  /// it is not a genre — the same book belongs here AND under its own
  /// subject.
  List<CatalogEntry> _top = const [];

  /// What is on screen instead of the rows, and WHICH KIND it is.
  ///
  /// These were one field. The typing filter and the network search both
  /// wrote to it, so one keystroke after a search silently replaced every
  /// fetched book with whatever happened to be on the shelf already — and
  /// nothing recorded which of the two the screen was showing, so nothing
  /// could offer to fetch a second page of it.
  List<CatalogEntry>? _localHits;
  List<CatalogEntry>? _found;

  /// The query [_found] was fetched for. Not the text in the field, which
  /// moves on the moment the reader types again.
  String? _foundFor;

  bool _loadingMoreSearch = false;
  final Set<int> _downloading = {};
  String _status = '';

  GrimmicTheme get t => themeFor(widget.settings);

  @override
  void initState() {
    super.initState();
    // Something to look at from the first frame. Every row used to be a
    // round trip to Gutendex, so with no connection this was an empty
    // screen with a spinner, and on a slow one it was empty for seconds.
    for (final genre in seedGenres) {
      final rows =
          seedCatalogue.where((e) => e.genre == genre).toList();
      if (rows.isNotEmpty) _rows[genre] = rows;
    }
    _loadRows();
  }

  @override
  void dispose() {
    _search.dispose();
    for (final c in _rowCtl.values) {
      c.dispose();
    }
    if (widget.catalog == null) _catalog.close();
    super.dispose();
  }

  bool _failed = false;

  /// Fetch the genre rows CONCURRENTLY.
  ///
  /// One after another meant eleven round trips to Gutendex before the page
  /// was full, and nothing at all on screen until the first returned — over
  /// thirty seconds of blank spinner on a real tablet. In parallel the page
  /// fills as fast as the slowest single request.
  ///
  /// Order comes from [genreKeywords], not from arrival, or the rows would
  /// shuffle themselves as each response landed.
  Future<void> _loadRows() async {
    setState(() => _failed = false);
    var any = false;
    // the hundred, alongside the rows rather than before them: it is four
    // requests and nothing else should wait on it
    unawaited(_catalog.top100().then((top) {
      if (!mounted || top.isEmpty) return;
      setState(() => _top = top);
    }));
    await Future.wait(genreKeywords.keys.map((genre) async {
      final list = await _catalog.byGenre(genre);
      if (!mounted || list.isEmpty) return;
      any = true;
      // live results first, then whatever of the baked shelf they did not
      // already cover — a row should GROW when the network answers, never
      // shrink or shuffle
      setState(() => _rows[genre] = _merge(list, _rows[genre] ?? const []));
    }));
    if (!mounted) return;
    // Offline the baked shelf stands on its own, so this is only a failure
    // when there is nothing at all to show.
    if (!any && _rows.isEmpty) setState(() => _failed = true);
  }

  /// [live] first, then anything in [seed] it did not already include.
  static List<CatalogEntry> _merge(
      List<CatalogEntry> live, List<CatalogEntry> seed) {
    final seen = {for (final e in live) e.gid};
    return [...live, ...seed.where((e) => seen.add(e.gid))];
  }

  /// One more page on the end of a genre row.
  ///
  /// Two things went wrong here. The row was REPLACED with what the
  /// catalogue holds — and the catalogue only holds what the network sent,
  /// not the baked-in shelf this row was seeded with. A successful More
  /// therefore deleted the seed books: Adventure went from eighty tiles to
  /// sixty-four while genuinely fetching thirty-two new ones. Since the
  /// More tile is the last cell, the reader is standing at the far right
  /// when they press it, and a shorter row drops them straight back to a
  /// new end — which looks exactly like nothing having loaded.
  ///
  /// And when the fetch failed it failed in silence: no message, no change,
  /// the button back to 'More' as if it had not been pressed.
  Future<void> _loadMore(String genre) async {
    final grown = await _catalog.moreOfGenre(genre);
    if (!mounted) return;
    if (grown.isEmpty) {
      setState(() => _status = 'Could not fetch more $genre — try again.');
      return;
    }
    final before = _rows[genre]?.length ?? 0;
    setState(() {
      // What is already on the row STAYS where it is, and the new page
      // goes on the end — which is exactly where the reader is standing,
      // since they had to swipe to the end to press More. Merging the
      // other way round is right for the first load, where live results
      // should lead, but here it would deal the row again under their
      // finger and leave them looking at the middle of it.
      _rows[genre] = _merge(_rows[genre] ?? const [], grown);
      final added = (_rows[genre]?.length ?? 0) - before;
      _status = added > 0 ? '$added more in $genre' : '';
    });

    // ...and carry them into it. Standing at the end of the row is where
    // More is, so the books that arrive land exactly under the thumb that
    // pressed it: one cover appears where the button was, everything else
    // on screen stays put, and it reads as nothing having happened. A row
    // that walks itself forward one screen shows the reader what they
    // asked for.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _rowCtl[genre];
      if (c == null || !c.hasClients) return;
      final pos = c.position;
      final to = (pos.pixels + pos.viewportDimension * 0.85)
          .clamp(0.0, pos.maxScrollExtent);
      if (to <= pos.pixels) return;
      c.animateTo(to,
          duration: const Duration(milliseconds: 450), curve: Curves.easeOut);
    });
  }

  /// Filter what is already on screen, on every keystroke.
  ///
  /// Search only went to the network, and only when Enter was pressed, so
  /// looking for a book already in front of you meant waiting for a round
  /// trip that could fail. This answers instantly; the network merges in.
  void _filterLocally(String q) {
    final needle = q.trim().toLowerCase();
    if (needle.length < 2) {
      setState(() {
        _localHits = null;
        _found = null;
        _foundFor = null;
      });
      return;
    }
    // typing again leaves the fetched results behind
    if (_foundFor != null && q.trim() != _foundFor) {
      _found = null;
      _foundFor = null;
    }
    final here = <int>{};
    final hits = <CatalogEntry>[];
    for (final e in [
      for (final row in _rows.values) ...row,
      ...seedCatalogue,
    ]) {
      if (!here.add(e.gid)) continue;
      if (e.title.toLowerCase().contains(needle) ||
          e.author.toLowerCase().contains(needle)) {
        hits.add(e);
      }
    }
    setState(() => _localHits = hits);
  }

  Future<void> _runSearch(String q) async {
    final query = q.trim();
    if (query.length < 3) return;
    setState(() => _status = 'Searching…');
    final r = await _catalog.search(query);
    if (!mounted) return;
    setState(() {
      _found = r;
      _foundFor = query;
      _status = r.isEmpty ? 'Nothing found' : '';
    });
  }

  /// One more page of the search, the way a row takes one more page.
  Future<void> _loadMoreSearch() async {
    final query = _foundFor;
    if (query == null) return;
    setState(() => _loadingMoreSearch = true);
    final grown = await _catalog.moreOfSearch(query);
    if (!mounted) return;
    setState(() {
      _loadingMoreSearch = false;
      if (grown.isEmpty) {
        _status = 'Could not fetch more — try again.';
        return;
      }
      final added = grown.length - (_found?.length ?? 0);
      _found = grown;
      _status = added > 0 ? '$added more' : '';
    });
  }

  /// The whole catalogue, by letter.
  Future<void> _openAz() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AzScreen(
        settings: widget.settings,
        library: widget.library,
        // the A-Z hands a book straight back here, so there is one
        // preview and one download path in the app, not two
        onOpen: (e) async => _preview(e),
      ),
    ));
    if (mounted) setState(() {});
  }

  /// Already on the shelf? Then it should not be offered again.
  bool _owned(CatalogEntry e) => widget.library.books.any((b) =>
      b.source == 'gutenberg:${e.gid}' ||
      b.title.toLowerCase() == e.title.toLowerCase());

  Future<void> _download(CatalogEntry e) async {
    setState(() {
      _downloading.add(e.gid);
      _status = 'Downloading “${e.title}”…';
    });
    final bytes = await _catalog.download(e);
    if (!mounted) return;
    if (bytes == null) {
      setState(() {
        _downloading.remove(e.gid);
        _status = 'Could not download that one — try again.';
      });
      return;
    }
    final book = await widget.library.addBookBytes(
      bytes,
      ext: '.epub',
      title: e.title,
      author: e.author,
      source: 'gutenberg:${e.gid}',
    );
    // The cover is already on screen as a URL — keep it, or the book lands
    // on the shelf as a drawn placeholder despite the art existing.
    final art = await _catalog.fetchCover(e);
    if (art != null && art.isNotEmpty) {
      widget.library.writeCover(book, art);
      await widget.library.save();
    }
    if (!mounted) return;
    setState(() {
      _downloading.remove(e.gid);
      _status = '';
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('“${e.title}” is on your shelf'),
      duration: const Duration(seconds: 2),
      backgroundColor: t.panel,
    ));
  }

  @override
  Widget build(BuildContext context) {
    // fetched results win over the typing filter: they are what was
    // actually asked for, and they are the only kind that can go deeper
    final showing = _found ?? _localHits;
    final searching = showing != null;
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: [
            GrimmicHeader(
              title: 'Discover',
              theme: t,
              leading: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.chevron_left, color: t.fg),
                tooltip: 'Library',
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, gapXS),
              child: TextField(
                controller: _search,
                onChanged: _filterLocally,
                onSubmitted: _runSearch,
                style: TextStyle(color: t.fg),
                decoration: InputDecoration(
                  hintText: 'Search all of Project Gutenberg',
                  hintStyle: TextStyle(color: t.fgDim),
                  filled: true,
                  fillColor: t.card,
                  prefixIcon: Icon(Icons.search, color: t.fgDim),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: t.line)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: t.line)),
                ),
              ),
            ),
            // (the status line lives in the bar at the foot of the screen,
            // which is always there — saying it in two places at once put
            // the same sentence on screen twice and shoved the rows down)
            Expanded(
              child: searching
                  ? _grid(showing, live: _found != null)
                  : _rows.isEmpty
                      ? (_failed ? _offline() : _spinner())
                      : RefreshIndicator(
                          color: t.accent,
                          backgroundColor: t.panel,
                          onRefresh: _loadRows,
                          child: Builder(builder: (_) {
                            // rebuilt fresh each frame, in row order
                            _drawn.clear();
                            return ListView(
                              children: [
                                // The hundred leads, and deliberately does
                                // not claim its books: every one of them
                                // also belongs in its own genre row, which
                                // is where somebody browsing by subject
                                // will look for it.
                                if (_top.isNotEmpty)
                                  _row('Top 100', _top, claim: false),
                                // fixed order, whatever order they arrived in
                                for (final genre in genreKeywords.keys)
                                  if (_rows[genre] != null)
                                    _row(genre, _rows[genre]!),
                                const SizedBox(height: 20),
                              ],
                            );
                          }),
                        ),
            ),
            _bottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _spinner() =>
      Center(child: CircularProgressIndicator(color: t.accent, strokeWidth: 2));

  /// Nothing loaded. Offline, or Gutendex is down — either way, say so and
  /// give the reader a way to try again rather than spinning for ever.
  Widget _offline() => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off, color: t.fgDim, size: 34),
              const SizedBox(height: 12),
              Text('Could not reach the library.',
                  style: TextStyle(
                      color: t.fg, fontFamily: chromeFont, fontSize: textSection)),
              const SizedBox(height: 4),
              Text('Check your connection and try again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.fgDim, fontSize: textBody)),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _loadRows,
                style: ElevatedButton.styleFrom(
                    backgroundColor: t.accent, foregroundColor: t.accentFg),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );

  Widget _bottomBar() => Container(
        height: 64,
        decoration: BoxDecoration(
          color: t.bg,
          border: Border(top: BorderSide(color: t.line)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 8),
            // The desktop's ALL A-Z, which the phone never had: the rows
            // are eleven topics and search needs a title in mind, so
            // without this there was no way to simply LOOK at what is
            // there.
            TextButton(
              onPressed: _openAz,
              style: TextButton.styleFrom(foregroundColor: t.fg),
              child: const Text('A–Z'),
            ),
            const Spacer(),
            // The screen says its own name at the TOP now, like the others.
            // Saying it down here in caption grey was the mark of a screen
            // nobody had finished.
            Text(_status.isEmpty ? '' : _status,
                style: TextStyle(color: t.fgDim, fontSize: textBody)),
            const Spacer(),
          ],
        ),
      );

  /// Books already drawn higher up the page. Gutendex matches topics by
  /// substring, so a book tagged both "Adventure stories" and "Fiction"
  /// comes back in two rows — with two different genre labels.
  final Set<String> _drawn = {};

  /// One per genre strip, so a row that has just grown can carry the
  /// reader into what arrived.
  final Map<String, ScrollController> _rowCtl = {};

  ScrollController _ctlFor(String genre) =>
      _rowCtl.putIfAbsent(genre, ScrollController.new);

  /// [claim] marks a row's books as drawn, so no later row repeats them.
  /// The Top 100 does not claim: it is a cross-section of the others.
  Widget _row(String genre, List<CatalogEntry> entries,
      {bool claim = true}) {
    final shown = <CatalogEntry>[];
    final mine = <String>{};
    for (final e in entries) {
      if (_owned(e)) continue;
      final gid = '${e.gid}';
      final title = Catalog.dedupKey(e.title);
      if (claim) {
        if (!_drawn.add(gid)) continue;
        if (!_drawn.add(title)) continue;
      } else {
        // still no repeats WITHIN this row
        if (!mine.add(gid)) continue;
        if (!mine.add(title)) continue;
      }
      shown.add(e);
    }
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, gapM, gutter, gapS),
          child: Text(genre,
              style: TextStyle(
                  color: t.head,
                  fontFamily: chromeFont,
                  fontSize: textSection,
                  fontWeight: FontWeight.bold)),
        ),
        SizedBox(
          height: 218,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            controller: _ctlFor(genre),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            // one extra cell for More, so a row is not stuck at its first
            // page of results for ever
            itemCount: shown.length + (_catalog.hasMore(genre) ? 1 : 0),
            itemBuilder: (_, i) =>
                i < shown.length ? _tile(shown[i]) : _moreTile(genre),
          ),
        ),
      ],
    );
  }

  Widget _moreTile(String genre) => SizedBox(
        width: 116,
        child: Center(
          child: _moreButton(
            busy: _loadingMore.contains(genre),
            onPress: () async {
              setState(() => _loadingMore.add(genre));
              await _loadMore(genre);
              if (mounted) setState(() => _loadingMore.remove(genre));
            },
          ),
        ),
      );

  /// The one More control, so a row and a search page the same way and
  /// wait the same way.
  Widget _moreButton(
          {required bool busy, required Future<void> Function() onPress}) =>
      OutlinedButton(
        onPressed: busy ? null : () => onPress(),
        style: OutlinedButton.styleFrom(
            foregroundColor: t.fg, side: BorderSide(color: t.line)),
        child: busy
            ? _LoadingDots(on: t.accent, off: t.fgDim)
            : const Text('More'),
      );

  final Set<String> _loadingMore = {};

  /// [live] marks results that came from the network and can therefore
  /// be asked to go deeper. The typing filter's hits cannot: they are
  /// already everything the app is holding.
  Widget _grid(List<CatalogEntry> entries, {bool live = false}) {
    final seen = <String>{};
    final shown = <CatalogEntry>[];
    for (final e in entries) {
      if (_owned(e)) continue;
      if (!seen.add('${e.gid}')) continue;
      // page two of a search reliably brings another edition of a book
      // that was on page one
      if (!seen.add(Catalog.dedupKey(e.title))) continue;
      shown.add(e);
    }
    if (shown.isEmpty) {
      return Center(
        child: Text('Nothing to add here.',
            style: TextStyle(color: t.fgDim)),
      );
    }
    final more = live &&
        _foundFor != null &&
        _catalog.hasMoreSearch(_foundFor!);
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 132,
        childAspectRatio: 0.58,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: shown.length + (more ? 1 : 0),
      itemBuilder: (_, i) => i < shown.length
          ? _tile(shown[i])
          : _moreButton(
              busy: _loadingMoreSearch, onPress: _loadMoreSearch),
    );
  }

  Widget _tilePlaceholder(CatalogEntry e) => Container(
        width: 104,
        height: 150,
        color: t.card,
        padding: const EdgeInsets.all(6),
        child: Text(e.title,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: t.fgDim, fontFamily: chromeFont, fontSize: textCaption)),
      );

  Widget _tile(CatalogEntry e) {
    final busy = _downloading.contains(e.gid);
    return GestureDetector(
      onTap: busy ? null : () => _preview(e),
      child: SizedBox(
        width: 116,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: Image.network(
                    e.coverUrl,
                    width: 104,
                    height: 150,
                    fit: BoxFit.cover,
                    // A cold Discover over cellular is mostly this state.
                    // Show the titled card straight away and swap the art
                    // in, rather than leaving a row of empty boxes.
                    loadingBuilder: (_, child, progress) =>
                        progress == null ? child : _tilePlaceholder(e),
                    errorBuilder: (_, __, ___) => _tilePlaceholder(e),
                  ),
                ),
                if (busy)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black54,
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: t.accent),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(e.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.fg, fontSize: textCaption)),
            Text(e.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.fgDim, fontSize: textCaption)),
          ],
        ),
      ),
    );
  }

  void _preview(CatalogEntry e) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(e.title,
                  style: TextStyle(
                      color: t.head,
                      fontFamily: chromeFont,
                      fontSize: textTitle,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text([e.author, e.genre].where((s) => s.isNotEmpty).join('   ·   '),
                  style: TextStyle(color: t.fgDim, fontSize: textBody)),
              const SizedBox(height: 12),
              // Without this the sheet only repeats what the tile already
              // showed, so there is no reason to open it.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: FutureBuilder<String>(
                    future: _catalog.fetchSummary(e.gid),
                    builder: (_, snap) {
                      if (!snap.hasData) {
                        return Text('Looking it up…',
                            style: TextStyle(color: t.fgDim, fontSize: textBody));
                      }
                      if (snap.data!.isEmpty) {
                        return Text('No description for this one.',
                            style: TextStyle(color: t.fgDim, fontSize: textBody));
                      }
                      return Text(snap.data!,
                          style: TextStyle(
                              color: t.fg, fontSize: textBody, height: 1.45));
                    },
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  ElevatedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      _download(e);
                    },
                    style: ElevatedButton.styleFrom(
                        backgroundColor: t.accent,
                        foregroundColor: t.accentFg),
                    icon: const Icon(Icons.download, size: 18),
                    label: const Text('Add to shelf'),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Close', style: TextStyle(color: t.fg)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// Three dots that light up one after another, over and over.
///
/// A page from Gutendex can take twenty seconds when it is not already
/// cached, and for all of that time the More tile said '…' — a piece of
/// punctuation, sitting perfectly still. Nothing about it looked like
/// waiting rather than nothing having happened, which is exactly what a
/// reader concluded.
class _LoadingDots extends StatefulWidget {
  const _LoadingDots({required this.on, required this.off});

  /// The lit colour, and the colour of a dot waiting its turn.
  final Color on;
  final Color off;

  @override
  State<_LoadingDots> createState() => _LoadingDotsState();
}

class _LoadingDotsState extends State<_LoadingDots>
    with SingleTickerProviderStateMixin {
  static const _dots = 3;

  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        // the height a line of the button's own text would take, so the
        // tile does not change size when the dots replace the label
        height: 20,
        child: AnimatedBuilder(
          animation: _beat,
          builder: (_, __) => Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [for (var i = 0; i < _dots; i++) _dot(i)],
          ),
        ),
      );

  Widget _dot(int i) {
    // Each dot owns its own slot of the beat and rises through it — up and
    // back down — so the light travels along the row rather than the three
    // of them blinking together. The last slot is left empty, a rest
    // before the sweep starts again.
    final slot = (_beat.value * (_dots + 1) - i).clamp(0.0, 1.0);
    final lift = math.sin(slot * math.pi);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Transform.translate(
        offset: Offset(0, -3 * lift),
        child: Container(
          width: 5 + 2 * lift,
          height: 5 + 2 * lift,
          decoration: BoxDecoration(
            color: Color.lerp(widget.off, widget.on, lift),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}
