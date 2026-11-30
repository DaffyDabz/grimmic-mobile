/// Contents: chapters, in-book search, your notes and your bookmarks —
/// the desktop's ☰, Ctrl+F, highlights popup and bookmark list in one panel.
library;

import 'package:flutter/material.dart';

import '../core/store.dart';
import '../core/textproc.dart';
import 'theme.dart';

class SearchHit {
  const SearchHit(this.offset, this.sentenceIndex, this.preview);
  final int offset;
  final int sentenceIndex;
  final String preview;
}

/// Find every occurrence of [query], case-insensitively, with a little
/// context around each so the list is readable.
List<SearchHit> searchDocument(Document doc, String query, {int cap = 500}) {
  final q = query.trim().toLowerCase();
  if (q.length < 2) return const [];
  final hay = doc.display.toLowerCase();
  final hits = <SearchHit>[];
  var from = 0;
  while (hits.length < cap) {
    final at = hay.indexOf(q, from);
    if (at < 0) break;
    final idx = doc.sentenceAt(at);
    final s = doc.sentences.isEmpty ? null : doc.sentences[idx];
    final ctxStart = (at - 40).clamp(0, doc.display.length);
    final ctxEnd = (at + q.length + 60).clamp(0, doc.display.length);
    var preview = doc.display.substring(ctxStart, ctxEnd).replaceAll('\n', ' ');
    if (ctxStart > 0) preview = '…$preview';
    hits.add(SearchHit(at, s == null ? 0 : idx, preview.trim()));
    from = at + q.length;
  }
  return hits;
}

/// The chapters: every heading the parser found.
List<int> chapterIndexes(Document doc) {
  final out = <int>[];
  for (var i = 0; i < doc.sentences.length; i++) {
    if (doc.sentences[i].isHeading) out.add(i);
  }
  return out;
}

Future<void> showChaptersSheet(
  BuildContext context, {
  required Document doc,
  required GrimmicTheme theme,
  required int currentSentence,
  required void Function(int sentenceIndex) onJump,
  List<Highlight> highlights = const [],
  List<Bookmark> bookmarks = const [],
  void Function(Highlight h)? onDeleteHighlight,
  void Function(Bookmark b)? onDeleteBookmark,
  void Function(int charOffset)? onJumpToOffset,
  String initialQuery = '',
  void Function(String query)? onQueryChanged,
  /// 0 chapters, 1 notes, 2 bookmarks. The reader's bookmark control opens
  /// this sheet straight onto its own tab; everything else starts at the
  /// contents, as it always did.
  int initialTab = 0,
  /// Offered at the head of the Marks tab when the reader has wandered
  /// away from the furthest they had read.
  void Function()? onBackToFurthest,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: theme.panel,
    isScrollControlled: true,
    builder: (_) => _ChaptersSheet(
      initialTab: initialTab,
      onBackToFurthest: onBackToFurthest,
      doc: doc,
      theme: theme,
      currentSentence: currentSentence,
      onJump: onJump,
      highlights: highlights,
      bookmarks: bookmarks,
      onDeleteHighlight: onDeleteHighlight,
      onDeleteBookmark: onDeleteBookmark,
      onJumpToOffset: onJumpToOffset,
      initialQuery: initialQuery,
      onQueryChanged: onQueryChanged,
    ),
  );
}

class _ChaptersSheet extends StatefulWidget {
  const _ChaptersSheet({
    required this.doc,
    required this.theme,
    required this.currentSentence,
    required this.onJump,
    required this.highlights,
    required this.bookmarks,
    this.onDeleteHighlight,
    this.onDeleteBookmark,
    this.onJumpToOffset,
    this.initialQuery = '',
    this.onQueryChanged,
    this.initialTab = 0,
    this.onBackToFurthest,
  });

  final Document doc;
  final GrimmicTheme theme;
  final int currentSentence;
  final void Function(int sentenceIndex) onJump;
  final List<Highlight> highlights;
  final List<Bookmark> bookmarks;
  final void Function(Highlight h)? onDeleteHighlight;
  final void Function(Bookmark b)? onDeleteBookmark;

  /// Which tab to open on: 0 chapters, 1 notes, 2 bookmarks.
  final int initialTab;

  /// Back to the furthest the book has been read, if that is somewhere
  /// other than here.
  final void Function()? onBackToFurthest;

  /// Jump to a character offset — a search hit is a place in the text, not
  /// a sentence, and landing on the sentence loses the match.
  final void Function(int charOffset)? onJumpToOffset;

  /// The query is kept by the reader, so reopening the sheet after tapping
  /// a hit does not make you type it again.
  final String initialQuery;
  final void Function(String query)? onQueryChanged;

  @override
  State<_ChaptersSheet> createState() => _ChaptersSheetState();
}

class _ChaptersSheetState extends State<_ChaptersSheet> {
  late final _query = TextEditingController(text: widget.initialQuery);
  List<SearchHit> _hits = const [];
  late bool _searching = widget.initialQuery.trim().length >= 2;
  late int _tab = widget.initialTab; // 0 chapters, 1 notes, 2 bookmarks

  @override
  void initState() {
    super.initState();
    // reopening after tapping a hit should show the same results again
    if (_searching) _hits = searchDocument(widget.doc, widget.initialQuery);
  }

  late List<Highlight> _highlights = List.of(widget.highlights);
  late List<Bookmark> _bookmarks = List.of(widget.bookmarks);

  @override
  void dispose() {
    _query.dispose();
    _chapterScroll?.dispose();
    super.dispose();
  }

  void _run(String q) {
    widget.onQueryChanged?.call(q);
    setState(() {
      _searching = q.trim().length >= 2;
      _hits = _searching ? searchDocument(widget.doc, q) : const [];
    });
  }

  void _go(int sentenceIndex) {
    Navigator.of(context).pop();
    widget.onJump(sentenceIndex);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final chapters = chapterIndexes(widget.doc);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                child: TextField(
                  controller: _query,
                  onChanged: _run,
                  style: TextStyle(color: t.fg),
                  decoration: InputDecoration(
                    hintText: 'Search in this book',
                    hintStyle: TextStyle(color: t.fgDim),
                    prefixIcon: Icon(Icons.search, color: t.fgDim),
                    filled: true,
                    fillColor: t.card,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: t.line)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: t.line)),
                  ),
                ),
              ),
              if (_searching)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                      _hits.isEmpty
                          ? 'No matches'
                          : '${_hits.length} match${_hits.length == 1 ? '' : 'es'}',
                      style: TextStyle(color: t.fgDim, fontSize: textCaption)),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final (i, label) in [
                        (0, 'Chapters'),
                        (1, 'Notes (${_highlights.length})'),
                        (2, 'Marks (${_bookmarks.length})'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: _tab == i,
                          selectedColor: t.accent,
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(
                              fontSize: textCaption,
                              color: _tab == i ? t.accentFg : t.fg),
                          onSelected: (_) => setState(() => _tab = i),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: _searching
                    ? _searchList(t)
                    : switch (_tab) {
                        1 => _notesList(t),
                        2 => _marksList(t),
                        _ => _chapterList(t, chapters),
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchList(GrimmicTheme t) => ListView.builder(
        itemCount: _hits.length,
        itemBuilder: (_, i) {
          final h = _hits[i];
          return ListTile(
            dense: true,
            title: Text(h.preview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.fg, fontSize: textBody)),
            onTap: () {
              Navigator.of(context).pop();
              // go to the MATCH, not to the top of its sentence
              final byOffset = widget.onJumpToOffset;
              if (byOffset != null) {
                byOffset(h.offset);
              } else {
                widget.onJump(h.sentenceIndex);
              }
            },
          );
        },
      );

  /// Made once, so a rebuild does not snap the list back to where it opened.
  ScrollController? _chapterScroll;

  Widget _chapterList(GrimmicTheme t, List<int> chapters) {
    if (chapters.isEmpty) {
      return Center(
          child: Text('No chapters in this book',
              style: TextStyle(color: t.fgDim)));
    }
    // Open on the chapter being read, not on chapter one. In a book of
    // sixty chapters, opening the contents at the top means scrolling to
    // find where you already are before you can go anywhere else.
    final at = chapters.indexWhere((idx) =>
        idx <= widget.currentSentence &&
        (chapters.indexOf(idx) + 1 >= chapters.length ||
            chapters[chapters.indexOf(idx) + 1] > widget.currentSentence));
    const rowHeight = 56.0;
    return ListView.builder(
      controller: _chapterScroll ??= ScrollController(
          initialScrollOffset: at <= 1 ? 0 : (at - 1) * rowHeight),
      itemCount: chapters.length,
      itemBuilder: (_, i) {
        final idx = chapters[i];
        final here = idx <= widget.currentSentence &&
            (i + 1 >= chapters.length ||
                chapters[i + 1] > widget.currentSentence);
        return ListTile(
          dense: true,
          title: Text(
            widget.doc.sentences[idx].text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: here ? t.accent : t.fg,
              fontFamily: chromeFont,
              fontWeight: here ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          onTap: () => _go(idx),
        );
      },
    );
  }

  Widget _notesList(GrimmicTheme t) {
    if (_highlights.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
              'No notes yet.\nPress and hold a sentence.',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.fgDim)),
        ),
      );
    }
    return ListView.builder(
      itemCount: _highlights.length,
      itemBuilder: (_, i) {
        final h = _highlights[i];
        return ListTile(
          dense: true,
          title: Text('“${h.preview}”',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: t.fg,
                  fontFamily: chromeFont,
                  backgroundColor: t.userHlBg)),
          subtitle: h.note.isEmpty
              ? null
              : Text(h.note,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.fgDim, fontSize: textCaption)),
          trailing: widget.onDeleteHighlight == null
              ? null
              : IconButton(
                  icon: Icon(Icons.close, size: 16, color: t.fgDim),
                  onPressed: () {
                    widget.onDeleteHighlight!(h);
                    setState(() => _highlights =
                        _highlights.where((x) => !identical(x, h)).toList());
                  },
                ),
          onTap: () => _go(widget.doc.sentenceAt(h.start)),
        );
      },
    );
  }

  Widget _marksList(GrimmicTheme t) {
    final back = widget.onBackToFurthest;
    final lead = back == null
        ? null
        : ListTile(
            dense: true,
            leading: Icon(Icons.my_location, color: t.markFg, size: 20),
            title: Text('Back to where you had read to',
                style: TextStyle(color: t.fg)),
            onTap: () {
              Navigator.of(context).pop();
              back();
            },
          );
    if (_bookmarks.isEmpty) {
      if (lead != null) {
        return ListView(children: [
          lead,
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('No bookmarks yet.',
                textAlign: TextAlign.center,
                style: TextStyle(color: t.fgDim)),
          ),
        ]);
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('No bookmarks yet.',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.fgDim)),
        ),
      );
    }
    if (lead != null) {
      return ListView(children: [
        lead,
        const Divider(height: 1),
        for (var i = 0; i < _bookmarks.length; i++) _markTile(t, i),
      ]);
    }
    return ListView.builder(
      itemCount: _bookmarks.length,
      itemBuilder: (_, i) => _markTile(t, i),
    );
  }

  Widget _markTile(GrimmicTheme t, int i) {
    final b = _bookmarks[i];
    return ListTile(
      dense: true,
      leading: Icon(Icons.bookmark, size: 16, color: t.accent),
      title: Text(b.name.isEmpty ? b.preview : b.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: t.fg, fontFamily: chromeFont)),
      trailing: widget.onDeleteBookmark == null
          ? null
          : IconButton(
              icon: Icon(Icons.close, size: 16, color: t.fgDim),
              onPressed: () {
                widget.onDeleteBookmark!(b);
                setState(() => _bookmarks =
                    _bookmarks.where((x) => !identical(x, b)).toList());
              },
            ),
      onTap: () => _go(b.idx),
    );
  }
}
