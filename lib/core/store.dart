/// The library: books, shelves, bookmarks, highlights and reading progress.
/// Same shapes and same JSON as the desktop's reader/store.py, so a library
/// moved between them stays intelligible.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'loaders.dart';
import 'manga.dart';
import 'textproc.dart';

const List<String> defaultShelves = [
  'Currently Reading',
  'Want to Read',
  'Completed',
];
const double autoCompleteAt = 0.95;
const int recentReadDays = 30;

class Bookmark {
  Bookmark({required this.idx, required this.preview, required this.ts,
      this.name = ''});
  int idx;
  String preview;
  double ts;
  String name;

  Map<String, dynamic> toJson() =>
      {'idx': idx, 'preview': preview, 'ts': ts, 'name': name};

  static Bookmark fromJson(Map<String, dynamic> j) => Bookmark(
        idx: (j['idx'] ?? 0) as int,
        preview: (j['preview'] ?? '') as String,
        ts: ((j['ts'] ?? 0) as num).toDouble(),
        name: (j['name'] ?? '') as String,
      );
}

class Highlight {
  Highlight({required this.start, required this.end, required this.preview,
      required this.ts, this.note = ''});
  int start;
  int end;
  String preview;
  double ts;
  String note;

  Map<String, dynamic> toJson() => {
        'start': start, 'end': end, 'preview': preview,
        'ts': ts, 'note': note,
      };

  static Highlight fromJson(Map<String, dynamic> j) => Highlight(
        start: (j['start'] ?? 0) as int,
        end: (j['end'] ?? 0) as int,
        preview: (j['preview'] ?? '') as String,
        ts: ((j['ts'] ?? 0) as num).toDouble(),
        note: (j['note'] ?? '') as String,
      );
}

class Book {
  Book({
    required this.id,
    required this.title,
    required this.file,
    required this.ext,
    this.author = '',
    this.cover = '',
    this.position = 0,
    this.furthest = 0,
    this.total = 0,
    this.addedTs = 0,
    this.lastReadTs = 0,
    this.source = '',
    this.favorite = false,
    this.shelf = '',
    this.shelfOrder = 0,
    this.anchor = '',
    this.rtl,
    this.spreadOffset = 0,
  });

  final String id;
  String title;
  String file; // filename inside the library folder
  String ext;
  String author;
  String cover;
  int position; // resume spot, as a sentence index
  int furthest; // high-water mark; only ever ratchets forward
  int total;
  double addedTs;
  double lastReadTs;
  String source;
  bool favorite;
  String shelf; // '' = automatic placement
  int shelfOrder;

  /// The opening words of the sentence [position] refers to.
  ///
  /// A position is an INDEX, and an index only means anything against the
  /// text it was counted in. Trimming the publisher's matter shortened every
  /// Gutenberg book by about six sentences at the front and, in illustrated
  /// ones, by a caption here and there through the middle — so every saved
  /// place quietly pointed at the wrong line. A few words of the sentence
  /// itself survive that. Written whenever the position is.
  String anchor;

  /// A pasted passage, not a book off the shelf.
  ///
  /// Recognised by the source it was filed under. It is a Book only
  /// because this reader can only open a Book; nothing that treats books
  /// as books — shelves, counts, Completed, resume-on-launch — should
  /// count it, and it is cleared away when its reader closes.
  bool get isQuickRead => source.startsWith(Library.quickReadSource);

  /// A manga or comic: pages of pictures, read in its own viewer.
  ///
  /// It has no sentences, so everything the reader does to text — speak
  /// it, follow it, resize it — has nothing to work on. [position],
  /// [furthest] and [total] count PAGES for these, not sentences.
  bool get isManga => ext == '.cbz';

  /// Which way this comic is read. Null = follow the app default.
  ///
  /// One setting for the whole library cannot be right for a shelf that
  /// holds both One Piece and Where's Waldo — whichever way it is thrown,
  /// half the comics open on their last page. It belongs to the BOOK.
  bool? rtl;

  /// Where a two-page spread starts pairing: 0 or 1.
  ///
  /// A bound book opens on a single page and only then falls into spreads,
  /// so its pairs are (2,3), (4,5) — left page even. Scans differ in how
  /// much front matter they include, and pairing one page out shows the
  /// left half of one drawing beside the right half of another.
  int spreadOffset;

  /// True if this comic runs right-to-left, manga fashion.
  bool readsRtl(bool byDefault) => rtl ?? byDefault;

  /// Progress reads the FURTHEST marker, not the resume spot.
  double get progress =>
      total <= 1 ? 0 : (furthest / (total - 1)).clamp(0.0, 1.0);

  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'file': file, 'ext': ext,
        'author': author, 'cover': cover, 'position': position,
        'furthest': furthest, 'total': total, 'added_ts': addedTs,
        'last_read_ts': lastReadTs, 'source': source, 'favorite': favorite,
        'shelf': shelf, 'shelf_order': shelfOrder, 'anchor': anchor,
        'rtl': rtl, 'spread_offset': spreadOffset,
      };

  /// Every field is read defensively: one book written by a different
  /// version, or by hand, must not take the whole library down with it.
  static Book fromJson(Map<String, dynamic> j) => Book(
        id: _str(j['id']),
        title: _str(j['title']),
        file: _str(j['file']),
        ext: _str(j['ext']),
        author: _str(j['author']),
        cover: _str(j['cover']),
        position: _int(j['position']),
        // an index written before `furthest` existed has no key at all; a
        // missing key means "as far as position", not "back to the start"
        furthest: j.containsKey('furthest')
            ? _int(j['furthest'])
            : _int(j['position']),
        total: _int(j['total']),
        addedTs: _num(j['added_ts']),
        lastReadTs: _num(j['last_read_ts']),
        source: _str(j['source']),
        favorite: j['favorite'] == true,
        shelf: _str(j['shelf']),
        shelfOrder: _int(j['shelf_order']),
        anchor: _str(j['anchor']),
        // absent in a library written before these existed, which must
        // keep loading: null simply means "follow the app default"
        rtl: j['rtl'] is bool ? j['rtl'] as bool : null,
        spreadOffset: _int(j['spread_offset']),
      );
}

String _str(Object? v) => v == null ? '' : '$v';
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;

double _now() => DateTime.now().millisecondsSinceEpoch / 1000.0;

class Library {
  Library(this.root);

  /// Application documents directory; books live under root/library.
  final Directory root;

  List<Book> books = [];
  Map<String, List<Bookmark>> bookmarks = {};
  Map<String, List<Highlight>> highlights = {};
  List<String> shelves = List.of(defaultShelves);
  List<String> rankedShelves = ['Completed'];

  /// Where a removed book had got to, kept against its source path so
  /// re-adding it resumes instead of starting over. The desktop persists
  /// this key too; dropping it would clobber a shared index.
  Map<String, Map<String, dynamic>> removedProgress = {};

  /// Set when the index could not be read but is known to exist. Saving over
  /// a file we failed to READ would turn a temporary lock into permanent
  /// data loss, so once this is set nothing is written.
  bool readOnly = false;

  Directory get libraryDir => Directory(p.join(root.path, 'library'));
  Directory get coversDir => Directory(p.join(root.path, 'covers'));
  File get indexFile => File(p.join(root.path, 'library.json'));

  String bookPath(Book b) => p.join(libraryDir.path, b.file);
  String coverPath(Book b) => p.join(coversDir.path, b.cover);

  /// Keep a book's cover image. [name] should carry the right extension.
  void writeCover(Book book, List<int> bytes, {String ext = '.jpg'}) {
    if (bytes.isEmpty) return;
    try {
      if (!coversDir.existsSync()) coversDir.createSync(recursive: true);
      final name = '${book.id}$ext';
      File(p.join(coversDir.path, name)).writeAsBytesSync(bytes);
      book.cover = name;
    } catch (_) {
      // a missing cover is a drawn placeholder, not a failure
    }
  }

  Future<void> load() async {
    if (!libraryDir.existsSync()) libraryDir.createSync(recursive: true);
    if (!indexFile.existsSync()) return;

    String text;
    try {
      // Decoded leniently on purpose. A single bad byte — a truncated write,
      // a file synced half-way — used to raise the same exception as "the
      // file is locked", and that path leaves the app permanently and
      // silently read-only: an empty shelf, no backup taken, and every
      // edit from then on quietly discarded. A malformed byte should fall
      // through to the corrupt-index path below, which keeps a copy.
      text = utf8.decode(indexFile.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      // The file is there and we could not read it — locked, or permissions.
      // Do NOT start an empty library over the top of it.
      readOnly = true;
      return;
    }

    Map<String, dynamic> raw;
    try {
      raw = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      // corrupt index: keep the evidence rather than overwrite it
      var kept = false;
      try {
        indexFile.copySync('${indexFile.path}.corrupt-${_now().toInt()}.bak');
        kept = true;
      } catch (_) {}
      // if we could not even take a copy, refuse to write over the original
      readOnly = !kept;
      return;
    }

    // Everything below is per-row tolerant: one bad book must not stop the
    // app from opening, which is what a hard cast at the top level does.
    books = [];
    for (final b in _list(raw['books'])) {
      try {
        if (b is Map) books.add(Book.fromJson(b.cast<String, dynamic>()));
      } catch (_) {
        continue;
      }
    }
    // an id-less row would silently share bookmarks, highlights and its
    // library filename with every other id-less row
    for (final b in books) {
      if (b.id.isEmpty || b.file.isEmpty) {
        books = books.where((x) => x.id.isNotEmpty && x.file.isNotEmpty)
            .toList();
        break;
      }
    }

    bookmarks = _readAnnotations(raw['bookmarks'], Bookmark.fromJson);
    for (final list in bookmarks.values) {
      list.sort((a, b) => a.idx.compareTo(b.idx));
    }
    highlights = _readAnnotations(raw['highlights'], Highlight.fromJson);
    for (final list in highlights.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }

    final sh = _list(raw['shelves'])
        .map(_str)
        .where((s) => s.trim().isNotEmpty)
        .toList();
    if (sh.isNotEmpty) shelves = sh;
    final rk = _list(raw['ranked_shelves'])
        .map(_str)
        .where((s) => s.trim().isNotEmpty)
        .toList();
    rankedShelves = rk;

    final rp = raw['removed_progress'];
    if (rp is Map) {
      removedProgress = {
        for (final e in rp.entries)
          if (e.value is Map)
            '${e.key}': (e.value as Map).cast<String, dynamic>(),
      };
    }
  }

  static List<Object?> _list(Object? v) => v is List ? v : const [];

  static Map<String, List<T>> _readAnnotations<T>(
      Object? raw, T Function(Map<String, dynamic>) parse) {
    final out = <String, List<T>>{};
    if (raw is! Map) return out;
    for (final entry in raw.entries) {
      final id = '${entry.key}';
      final items = <T>[];
      for (final m in _list(entry.value)) {
        try {
          if (m is Map) items.add(parse(m.cast<String, dynamic>()));
        } catch (_) {
          continue;
        }
      }
      if (items.isNotEmpty) out[id] = items;
    }
    return out;
  }

  Future<void> save() async {
    if (readOnly) return; // see [readOnly]
    final data = {
      'version': 1,
      'books': books.map((b) => b.toJson()).toList(),
      'bookmarks': bookmarks.map((k, v) =>
          MapEntry(k, v.map((m) => m.toJson()).toList()))
        ..removeWhere((_, v) => v.isEmpty),
      'highlights': highlights.map((k, v) =>
          MapEntry(k, v.map((h) => h.toJson()).toList()))
        ..removeWhere((_, v) => v.isEmpty),
      'shelves': shelves,
      'ranked_shelves': rankedShelves,
      'removed_progress': removedProgress,
    };
    // write beside the target then rename: a crash mid-write must never
    // leave a half-written index
    try {
      final tmp = File('${indexFile.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(data));
      tmp.renameSync(indexFile.path);
      lastSaveError = '';
    } on FileSystemException catch (e) {
      // Storage full, or the folder gone. The previous index is still on
      // disk and intact; losing this write must not take the app down —
      // this runs from dispose(), where a throw would crash on the way out.
      lastSaveError = '$e';
    }
  }

  /// Empty when the last save succeeded.
  String lastSaveError = '';

  Book? byId(String id) {
    for (final b in books) {
      if (b.id == id) return b;
    }
    return null;
  }

  Book? currentBook() {
    Book? best;
    for (final b in books) {
      // a quick read is the most recently read thing in the library while
      // it lasts, and resuming into a passage you pasted yesterday is not
      // what "open my book" means
      if (b.isQuickRead) continue;
      if (b.lastReadTs > 0 && (best == null || b.lastReadTs > best.lastReadTs)) {
        best = b;
      }
    }
    return best;
  }

  Set<String> recentlyRead() {
    final cur = currentBook();
    final cutoff = _now() - recentReadDays * 86400;
    return books
        .where((b) => b.lastReadTs >= cutoff && b.lastReadTs > 0 &&
            (cur == null || b.id != cur.id))
        .map((b) => b.id)
        .toSet();
  }

  /// Explicit placement wins; otherwise opened books are Currently Reading
  /// and untouched ones are Want to Read.
  String effectiveShelf(Book b) {
    if (b.shelf.isNotEmpty && shelves.contains(b.shelf)) return b.shelf;
    if (b.lastReadTs > 0) {
      return shelves.contains('Currently Reading')
          ? 'Currently Reading'
          : shelves.first;
    }
    return shelves.contains('Want to Read') ? 'Want to Read' : shelves.first;
  }

  List<Book> booksOnShelf(String name) {
    final members = books.where((b) => effectiveShelf(b) == name).toList();
    final ranked = members.where((b) => b.shelfOrder > 0).toList()
      ..sort((a, b) => a.shelfOrder.compareTo(b.shelfOrder));
    final rest = members.where((b) => b.shelfOrder <= 0).toList()
      ..sort((a, b) {
        if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
        final r = b.lastReadTs.compareTo(a.lastReadTs);
        return r != 0 ? r : b.addedTs.compareTo(a.addedTs);
      });
    return [...ranked, ...rest];
  }

  bool isRanked(String shelf) => rankedShelves.contains(shelf);

  void setBookShelf(Book b, String name) {
    final from = effectiveShelf(b);
    b.shelf = shelves.contains(name) ? name : '';
    b.shelfOrder = 0;
    // the shelf it left keeps its numbering contiguous
    if (from != effectiveShelf(b)) _renumber(from);
  }

  /// Add a shelf, keeping the name unique. Returns the name actually used.
  String addShelf(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return '';
    if (!shelves.contains(clean)) shelves.add(clean);
    return clean;
  }

  /// Remove a shelf; anything on it falls back to automatic placement.
  void removeShelf(String name) {
    if (!shelves.contains(name) || shelves.length <= 1) return;
    shelves.remove(name);
    rankedShelves.remove(name);
    for (final b in books) {
      if (b.shelf == name) {
        b.shelf = '';
        b.shelfOrder = 0;
      }
    }
  }

  /// Rename a shelf, carrying its books with it.
  bool renameShelf(String from, String to) {
    final clean = to.trim();
    if (clean.isEmpty || from == clean) return false;
    if (!shelves.contains(from) || shelves.contains(clean)) return false;
    shelves[shelves.indexOf(from)] = clean;
    if (rankedShelves.remove(from)) rankedShelves.add(clean);
    for (final b in books) {
      // books placed automatically have an empty shelf; renaming the shelf
      // they happen to land on must not pin them to it
      if (b.shelf == from) b.shelf = clean;
    }
    return true;
  }

  /// Move a shelf up (-1) or down (+1) the library screen.
  bool moveShelf(String name, int delta) {
    final at = shelves.indexOf(name);
    final to = at + delta;
    if (at < 0 || to < 0 || to >= shelves.length) return false;
    shelves.removeAt(at);
    shelves.insert(to, name);
    return true;
  }

  void setRanked(String shelf, bool ranked) {
    if (ranked) {
      if (!rankedShelves.contains(shelf)) rankedShelves.add(shelf);
      _renumber(shelf);
    } else {
      rankedShelves.remove(shelf);
    }
  }

  /// Move a book one place up (-1) or down (+1) its own shelf. Ordering is
  /// explicit from then on, so the automatic sort cannot undo it.
  bool moveOnShelf(Book b, int delta) {
    final shelf = effectiveShelf(b);
    final order = booksOnShelf(shelf);
    final at = order.indexWhere((x) => x.id == b.id);
    final to = at + delta;
    if (at < 0 || to < 0 || to >= order.length) return false;
    order.removeAt(at);
    order.insert(to, b);
    for (var i = 0; i < order.length; i++) {
      order[i].shelfOrder = i + 1;
    }
    return true;
  }

  /// Close the gaps in a shelf's explicit ordering.
  void _renumber(String shelf) {
    final order = booksOnShelf(shelf);
    var n = 0;
    for (final b in order) {
      if (b.shelfOrder > 0) b.shelfOrder = ++n;
    }
  }

  /// ≥95% read files a book on Completed, unless it was deliberately put on
  /// a custom shelf (workflow shelves do not block it).
  bool maybeAutocomplete(Book b) {
    // a pasted passage is not a book, and finishing one is not an
    // achievement — it is two sentences long and over before it starts
    if (b.isQuickRead) return false;
    if (b.shelf.isNotEmpty &&
        b.shelf != 'Currently Reading' &&
        b.shelf != 'Want to Read') {
      return false;
    }
    if (b.total <= 1 || b.progress < autoCompleteAt) return false;
    if (!shelves.contains('Completed')) return false;
    b.shelf = 'Completed';
    b.shelfOrder = 0;
    return true;
  }

  /// Clear away any pasted passage left behind by a crash.
  ///
  /// A quick read is cleared when its reader is closed. If the app dies
  /// while one is open there is nobody to do that, and the paste would
  /// turn into a permanent book — the one thing it is not. Answers how
  /// many it swept, so a caller knows whether to save.
  Future<int> sweepQuickReads() async {
    final stale = books.where((b) => b.isQuickRead).toList();
    for (final b in stale) {
      await removeBook(b, remember: false);
    }
    return stale.length;
  }

  /// Is this file already on the shelf?
  ///
  /// Compared on name and size, not on path: the picker hands back a cache
  /// copy on Android, so the source path differs every time and a path
  /// comparison would never match. Two cards for one book would each keep
  /// their own progress.
  bool alreadyHave(File src) {
    final name = p.basename(src.path).toLowerCase();
    final int size;
    try {
      size = src.lengthSync();
    } catch (_) {
      return false;
    }
    for (final b in books) {
      if (p.basename(b.source).toLowerCase() == name) return true;
      final f = File(bookPath(b));
      try {
        if (f.existsSync() && f.lengthSync() == size && b.ext ==
            p.extension(src.path).toLowerCase()) {
          return true;
        }
      } catch (_) {
        continue;
      }
    }
    return false;
  }

  /// Copy a file into the library and index it.
  Future<Book> addBook(File src, {String? title, String? author}) async {
    if (!libraryDir.existsSync()) libraryDir.createSync(recursive: true);
    final ext = p.extension(src.path).toLowerCase();
    final id = _newId();
    final name = '$id$ext';
    src.copySync(p.join(libraryDir.path, name));

    // Ask the book what it is called before falling back to its filename.
    // There is no rename in the app, so "pg1342-images" would be permanent.
    final meta = ext == '.epub' ? readEpubMeta(src) : const BookMeta();

    final book = Book(
      id: id,
      title: title ??
          (meta.title.isNotEmpty
              ? meta.title
              : p.basenameWithoutExtension(src.path)),
      file: name,
      ext: ext,
      author: author ?? meta.author,
      addedTs: _now(),
      source: src.path,
    );
    books.add(book);
    if (meta.cover != null) {
      writeCover(book, meta.cover!, ext: _imageExt(meta.cover!));
    }
    _describeManga(book);
    _restoreProgress(book, src.path, src.lengthSync());
    await save();
    return book;
  }

  /// Give a manga its cover and its length up front.
  ///
  /// A text book learns its [Book.total] when the reader parses it. A
  /// manga is never parsed, so without this the shelf would show a
  /// drawn placeholder and a progress bar that could never move.
  void _describeManga(Book book) {
    if (!book.isManga) return;
    try {
      final v = MangaBook.open(bookPath(book));
      try {
        book.total = v.length;
        final first = v.page(0);
        if (first != null) {
          writeCover(book, first, ext: _imageExt(first));
        }
      } finally {
        v.close();
      }
    } catch (_) {
      // an unreadable CBZ still lands on the shelf, and says so when opened
    }
  }

  /// Sniff the image type, so the file on disk has an honest extension.
  static String _imageExt(List<int> bytes) {
    if (bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50) {
      return '.png';
    }
    return '.jpg';
  }

  /// Index a book we already hold the bytes for (a Discover download).
  /// Writes straight into the library — no temp file, and nothing that
  /// needs a platform channel.
  Future<Book> addBookBytes(
    List<int> bytes, {
    required String ext,
    required String title,
    String author = '',
    String source = '',
  }) async {
    if (!libraryDir.existsSync()) libraryDir.createSync(recursive: true);
    final id = _newId();
    final name = '$id$ext';
    File(p.join(libraryDir.path, name)).writeAsBytesSync(bytes);

    // The caller's title wins — Discover knows what it downloaded. The
    // epub is asked only for what the caller did not supply, and for its
    // cover, which no caller has.
    final meta = ext == '.epub' ? readEpubMetaBytes(bytes) : const BookMeta();

    final book = Book(
      id: id,
      title: title,
      file: name,
      ext: ext,
      author: author.isNotEmpty ? author : meta.author,
      addedTs: _now(),
      source: source,
    );
    books.add(book);
    if (meta.cover != null) {
      writeCover(book, meta.cover!, ext: _imageExt(meta.cover!));
    }
    _describeManga(book);
    if (source.isNotEmpty) {
      _restoreProgress(book, source, bytes.length);
    }
    await save();
    return book;
  }

  /// [remember] keeps where they had got to, in case the same file is
  /// added again. A quick read passes false: it is being cleared away
  /// rather than removed, and it is never coming back.
  Future<void> removeBook(Book b, {bool remember = true}) async {
    // stash where they had got to, so re-adding the same file resumes.
    // The book's own copy is the same bytes as the file it came from, and
    // it is still here — the source may be long gone.
    var bytes = 0;
    try {
      bytes = File(bookPath(b)).lengthSync();
    } catch (_) {}
    final key =
        remember ? progressKey(b.source.isEmpty ? b.title : b.source, bytes) : '';
    // nothing worth remembering about a book nobody opened
    final worthKeeping = b.position > 0 ||
        b.furthest > 0 ||
        (bookmarks[b.id]?.isNotEmpty ?? false) ||
        (highlights[b.id]?.isNotEmpty ?? false);
    if (key.isNotEmpty && worthKeeping) {
      removedProgress[key] = {
        'position': b.position,
        'furthest': b.furthest,
        'total': b.total,
        'last_read_ts': b.lastReadTs,
        'bookmarks': (bookmarks[b.id] ?? []).map((m) => m.toJson()).toList(),
        'highlights': (highlights[b.id] ?? []).map((h) => h.toJson()).toList(),
      };
      while (removedProgress.length > rememberedRemovals) {
        removedProgress.remove(removedProgress.keys.first);
      }
    }
    books.removeWhere((x) => x.id == b.id);
    bookmarks.remove(b.id);
    highlights.remove(b.id);
    try {
      File(bookPath(b)).deleteSync();
    } catch (_) {}
    // and its cover, which is otherwise left behind for ever — a library
    // churned through over a year leaves megabytes of pictures of books
    // that are no longer there
    if (b.cover.isNotEmpty) {
      try {
        File(coverPath(b)).deleteSync();
      } catch (_) {}
    }
    await save();
  }

  /// Give a re-added book back what it had before it was removed.
  void _restoreProgress(Book book, String sourcePath, int bytes) {
    final key = progressKey(sourcePath, bytes);
    if (key.isEmpty) return;
    final saved = removedProgress.remove(key);
    if (saved == null) return;
    book.position = _int(saved['position']);
    book.furthest = _int(saved['furthest']);
    book.total = _int(saved['total']);
    book.lastReadTs = _num(saved['last_read_ts']);
    final marks = <Bookmark>[];
    for (final m in _list(saved['bookmarks'])) {
      if (m is Map) marks.add(Bookmark.fromJson(m.cast<String, dynamic>()));
    }
    if (marks.isNotEmpty) bookmarks[book.id] = marks;
    final hl = <Highlight>[];
    for (final h in _list(saved['highlights'])) {
      if (h is Map) hl.add(Highlight.fromJson(h.cast<String, dynamic>()));
    }
    if (hl.isNotEmpty) highlights[book.id] = hl;
  }

  /// The prefix a pasted passage is filed under.
  ///
  /// On the desktop a quick read is never written down at all — there is
  /// no Book, so nothing can shelve it, complete it or resume it. This
  /// reader has to open a Book, so the paste becomes one; this prefix is
  /// how everything that treats books AS books knows to leave it alone,
  /// and how the sweep at launch finds one left behind by a crash.
  static const String quickReadSource = 'quick read ';

  /// How a removed book is recognised if it ever comes back.
  ///
  /// This was the source PATH. On Android a book added through the picker
  /// arrives from a cache directory under a fresh name every time, so the
  /// path never matched twice: resume-after-remove never once fired for a
  /// sideloaded book, and every removal left an entry in library.json that
  /// could never be read again. Name and size are what [alreadyHave] uses
  /// to recognise the same book, so this uses them too.
  static String progressKey(String source, int bytes) {
    final name =
        p.basename(source.replaceAll('\\', '/')).trim().toLowerCase();
    if (name.isEmpty) return '';
    return '$name|$bytes';
  }

  /// How many removed books to remember. Without a limit this grew by one
  /// entry every time a book was removed, for the life of the library.
  static const int rememberedRemovals = 60;

  // ------------------------------------------------ anchoring a place

  /// Enough words to be unmistakable, few enough to survive a reflow.
  static const int anchorLen = 60;

  /// The words to remember a place by.
  static String anchorFor(Document doc, int idx) {
    if (doc.sentences.isEmpty) return '';
    final i = idx.clamp(0, doc.sentences.length - 1);
    final s = doc.sentences[i];
    final text = doc.display.substring(s.start, s.end).split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty).join(' ');
    return text.length <= anchorLen ? text : text.substring(0, anchorLen);
  }

  /// Where those words are now, or null if they are not there.
  ///
  /// Nearest to [near] wins: a short line can repeat across a book, and the
  /// reader was somewhere in particular.
  static int? findAnchor(Document doc, String anchor, {int near = 0}) {
    if (anchor.isEmpty || doc.sentences.isEmpty) return null;
    final want =
        anchor.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
    int? best;
    for (var i = 0; i < doc.sentences.length; i++) {
      final s = doc.sentences[i];
      final text = doc.display
          .substring(s.start, s.end)
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .join(' ');
      final hit = text.startsWith(want) ||
          (text.isNotEmpty &&
              want.startsWith(
                  text.substring(0, text.length.clamp(0, want.length))));
      if (!hit) continue;
      if (best == null || (i - near).abs() < (best - near).abs()) best = i;
    }
    return best;
  }

  /// Put [book.position] back on the words it was saved against.
  ///
  /// Does nothing when the anchor still matches, which is every ordinary
  /// open. Returns true when the place actually moved.
  bool reanchor(Book book, Document doc) {
    if (book.anchor.isEmpty || doc.sentences.isEmpty) return false;
    final here = anchorFor(doc, book.position);
    final head = book.anchor.length < 40 ? book.anchor.length : 40;
    if (here.startsWith(book.anchor.substring(0, head)) ||
        (here.isNotEmpty &&
            book.anchor.startsWith(
                here.substring(0, here.length.clamp(0, head))))) {
      return false; // still pointing at the right words
    }
    final found = findAnchor(doc, book.anchor, near: book.position);
    if (found == null || found == book.position) return false;
    final moved = found - book.position;
    book.position = found;
    // the high-water mark counted in the same text, so it moved with it
    book.furthest =
        (book.furthest + moved).clamp(0, doc.sentences.length - 1);
    for (final m in marksFor(book.id)) {
      final at = findAnchor(doc, m.preview, near: m.idx);
      if (at != null) m.idx = at;
    }
    return true;
  }

  List<Bookmark> marksFor(String id) => bookmarks[id] ?? const [];
  List<Highlight> highlightsFor(String id) => highlights[id] ?? const [];

  void addHighlight(String id, int start, int end, String preview) {
    (highlights[id] ??= []).add(Highlight(
        start: start, end: end,
        preview: preview.length > 120 ? preview.substring(0, 120) : preview,
        ts: _now()));
    highlights[id]!.sort((a, b) => a.start.compareTo(b.start));
  }

  /// Bookmarks read best in reading order, not in the order they were made.
  void addBookmark(String id, Bookmark mark) {
    (bookmarks[id] ??= []).add(mark);
    bookmarks[id]!.sort((a, b) => a.idx.compareTo(b.idx));
  }

  /// Take a mark off. Matching on identity, not on index: two marks can
  /// sit on the same spot, and removing one must not take the other.
  void removeBookmark(String id, Bookmark mark) {
    final marks = bookmarks[id];
    if (marks == null) return;
    marks.removeWhere((m) => identical(m, mark));
    if (marks.isEmpty) bookmarks.remove(id);
  }

  static final Random _rand = Random.secure();

  /// 40 random bits, like the desktop's uuid4().hex[:10]. A timestamp is a
  /// bad id here: adding several books from the picker happens inside one
  /// millisecond, and two books sharing an id share their file, their
  /// bookmarks and their highlights.
  static String _newId() => List.generate(
      5, (_) => _rand.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
