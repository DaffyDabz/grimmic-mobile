/// Discover: browse and download free books from Project Gutenberg, on the
/// phone, with no desktop involved.
///
/// The desktop ships a baked seed list plus a 10 MB local index. Neither
/// belongs on a phone, so this searches Gutendex live and keeps a small
/// per-genre cache for the session.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

class CatalogEntry {
  const CatalogEntry({
    required this.gid,
    required this.title,
    required this.author,
    this.genre = '',
  });

  final int gid;
  final String title;
  final String author;
  final String genre;

  String get coverUrl =>
      'https://www.gutenberg.org/cache/epub/$gid/pg$gid.cover.medium.jpg';
  String get epubUrl => 'https://www.gutenberg.org/ebooks/$gid.epub.images';

  Map<String, dynamic> toJson() =>
      {'gid': gid, 'title': title, 'author': author, 'genre': genre};

  static CatalogEntry fromJson(Map<String, dynamic> j) => CatalogEntry(
        gid: j['gid'] as int,
        title: (j['title'] ?? '') as String,
        author: (j['author'] ?? '') as String,
        genre: (j['genre'] ?? '') as String,
      );
}

/// The genre rows, and the subject words that fill them.
///
/// These names ARE the seed shelf's names — the baked-in catalogue files
/// its books under a genre, and the screen draws one row per key here, so
/// a name in one and not the other strands every book behind it. Four
/// names had drifted apart: the seed's Fantasy, Children & Family, Humor
/// and Poetry had no row at all, and a hundred and three books sat in the
/// app unable to be seen. The desktop's list (reader/catalog.py GENRES) is
/// the one both now use, with History — which the phone had and the
/// desktop does not — kept, since it fills itself from the network.
///
/// Order is row order, and it is also precedence for [genreFromSubjects]:
/// the first keyword that matches wins, so the narrow genres come before
/// the broad ones.
const Map<String, List<String>> genreKeywords = {
  'Adventure': ['adventure', 'seafaring', 'pirates', 'voyages'],
  'Mystery & Detective': ['detective', 'mystery', 'crime'],
  'Horror & Gothic': ['horror', 'ghost', 'gothic'],
  'Science Fiction': ['science fiction'],
  'Fantasy': ['fantasy', 'fairy tales'],
  'Romance': ['love stories', 'romance'],
  'Children & Family': ['children', 'juvenile'],
  'Humor': ['humor', 'humorous', 'satire'],
  'History': ['history', 'biography'],
  'Philosophy': ['philosophy', 'ethics'],
  'Faith & Scripture': ['bible', 'religion', 'sacred'],
  'Poetry': ['poetry', 'drama'],
  // last, because 'fiction' and 'literature' match almost anything
  'Classic Literature': ['fiction', 'literature'],
};

String genreFromSubjects(List<String> subjects) {
  final blob = subjects.join(' ').toLowerCase();
  for (final entry in genreKeywords.entries) {
    for (final k in entry.value) {
      if (blob.contains(k)) return entry.key;
    }
  }
  return '';
}

class Catalog {
  Catalog({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, List<CatalogEntry>> _cache = {};

  static const _ua = {'User-Agent': 'Grimmic/1.0 (personal reader)'};

  List<CatalogEntry>? cached(String key) => _cache[key];

  /// Live search across the whole of Project Gutenberg.
  Future<List<CatalogEntry>> search(String query, {int pages = 1}) async {
    final key = 'q:$query';
    if (_cache.containsKey(key)) return _cache[key]!;
    var url = Uri.parse('https://gutendex.com/books/'
        '?languages=en&search=${Uri.encodeQueryComponent(query)}');
    final out = <CatalogEntry>[];
    var complete = true;
    String? cursor;
    for (var i = 0; i < pages; i++) {
      final page = await _fetch(url);
      if (page == null) {
        complete = false;
        break;
      }
      out.addAll(_parse(page));
      final next = page['next'];
      if (next is! String) break;
      cursor = next;
      url = Uri.parse(next);
    }
    // Keep the cursor, so a search can go past its first page. It used to
    // be read and thrown away — the one line that made search a dead end
    // while the genre rows could walk on.
    if (cursor != null) {
      _more[key] = cursor;
    } else {
      _more.remove(key);
    }
    // Never remember a failure. Caching an empty result turns one timeout
    // into a permanent "Nothing found" that no retry can clear.
    if (complete) _cache[key] = out;
    return out;
  }

  bool hasMoreSearch(String query) => _more.containsKey('q:$query');

  /// The next page of a search, appended to what is already held.
  ///
  /// The twin of [moreOfGenre], with one deliberate difference: a genre row
  /// stamps every book with the row it is in, and a search result must keep
  /// the genre its own subjects earned it.
  Future<List<CatalogEntry>> moreOfSearch(String query) async {
    final key = 'q:$query';
    final cursor = _more[key];
    if (cursor == null) return const [];
    final page = await _fetch(Uri.parse(cursor));
    if (page == null) return const [];
    final grown = [...?_cache[key], ..._parse(page)];
    final seen = <int>{};
    final unique = grown.where((e) => seen.add(e.gid)).toList();
    _cache[key] = unique;
    final next = page['next'];
    if (next is String) {
      _more[key] = next;
    } else {
      _more.remove(key);
    }
    return unique;
  }

  /// How many books a Top 100 row holds. The name is the promise.
  static const int topCount = 100;

  /// The hundred most downloaded books on Project Gutenberg.
  ///
  /// Gutendex orders by download count by default, and says so — `popular`
  /// is the sort it already uses for everything else this app asks for.
  /// Four pages of thirty-two, filtered the way every other row is
  /// filtered, and cut to a hundred. The ranking is the API's own; nothing
  /// here re-sorts it.
  ///
  /// The entries keep whatever genre their subjects earned them. Stamping
  /// them "Top 100" would take Moby-Dick out of Classic Literature, which
  /// is where somebody browsing for a classic would look for it.
  Future<List<CatalogEntry>> top100() async {
    const key = 't:top';
    if (_cache.containsKey(key)) return _cache[key]!;
    var url = Uri.parse(
        'https://gutendex.com/books/?languages=en&sort=popular');
    final out = <CatalogEntry>[];
    final seen = <int>{};
    var complete = true;
    for (var i = 0; i < 4 && out.length < topCount; i++) {
      final page = await _fetch(url);
      if (page == null) {
        complete = false;
        break;
      }
      for (final e in _parse(page)) {
        if (!seen.add(e.gid)) continue;
        out.add(e);
      }
      final next = page['next'];
      if (next is! String) break;
      url = Uri.parse(next);
    }
    final ranked =
        out.length > topCount ? out.sublist(0, topCount) : out;
    // A part-fetched hundred is not the hundred; ask again next time.
    if (complete && ranked.length >= topCount) _cache[key] = ranked;
    return ranked;
  }

  /// A genre row, by Gutenberg topic.
  Future<List<CatalogEntry>> byGenre(String genre, {int pages = 1}) async {
    final key = 'g:$genre';
    if (_cache.containsKey(key)) return _cache[key]!;
    final topic = genreKeywords[genre]?.first ?? genre;
    var url = Uri.parse('https://gutendex.com/books/'
        '?languages=en&topic=${Uri.encodeQueryComponent(topic)}');
    final out = <CatalogEntry>[];
    var complete = true;
    String? cursor;
    for (var i = 0; i < pages; i++) {
      final page = await _fetch(url);
      if (page == null) {
        complete = false;
        break;
      }
      out.addAll(_parse(page).map((e) => CatalogEntry(
            gid: e.gid, title: e.title, author: e.author, genre: genre,
          )));
      final next = page['next'];
      if (next is! String) break;
      cursor = next;
      url = Uri.parse(next);
    }
    // keep the cursor so the row can grow past its first page
    if (cursor != null) {
      _more[genre] = cursor;
    } else {
      _more.remove(genre);
    }
    if (complete) _cache[key] = out;
    return out;
  }

  /// Where each row and each search got to, so "More" can carry on from
  /// there. Genres are keyed by their own name, searches by `q:<query>` —
  /// the same shape [_cache] uses, and no genre is called q:anything.
  final Map<String, String> _more = {};

  bool hasMore(String genre) => _more.containsKey(genre);

  /// The next page of a genre row, appended to what is already cached.
  Future<List<CatalogEntry>> moreOfGenre(String genre) async {
    final cursor = _more[genre];
    if (cursor == null) return const [];
    final page = await _fetch(Uri.parse(cursor));
    if (page == null) return const [];
    final grown = [
      ...?_cache['g:$genre'],
      ..._parse(page).map((e) => CatalogEntry(
            gid: e.gid, title: e.title, author: e.author, genre: genre,
          )),
    ];
    // the same book can appear on two pages as the corpus shifts under us
    final seen = <int>{};
    final unique = grown.where((e) => seen.add(e.gid)).toList();
    _cache['g:$genre'] = unique;
    final next = page['next'];
    if (next is String) {
      _more[genre] = next;
    } else {
      _more.remove(genre);
    }
    return unique;
  }

  Future<Map<String, dynamic>?> _fetch(Uri url) async {
    // Gutendex answers a page it has cached in a tenth of a second and a
    // page it has not in thirty to fifty. Fifteen seconds was fail-fast
    // against the first and a guaranteed loss against the second — and the
    // retry went out immediately, against an origin still working on the
    // first request, so both attempts timed out together and the whole
    // thing came to nothing in half a minute. The desktop waits longer and
    // backs off between tries; so does this now.
    // Three chances rather than two long ones. Watching a real cold page:
    // two 45-second attempts both timed out, and then the very next press
    // came back in under forty seconds — because an attempt that times out
    // still leaves the page warming behind it. So the useful thing is to
    // come back and ASK AGAIN once it has had time to finish, not to sit
    // on a single request until it gives up.
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final r = await _client
            .get(url, headers: _ua)
            .timeout(const Duration(seconds: 25));
        if (r.statusCode != 200) return null;
        return jsonDecode(r.body) as Map<String, dynamic>;
      } catch (_) {
        if (attempt == 2) return null;
        await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
      }
    }
    return null;
  }

  /// Subjects the desktop screens out of a browsable shelf. The rows are
  /// fed by broad topic queries, so without this an unrelated search can
  /// surface things nobody browsing "Romance" asked for.
  static final RegExp _unwanted = RegExp(
      r'erotic|erotica|pornograph', caseSensitive: false);

  List<CatalogEntry> _parse(Map<String, dynamic> page) {
    final out = <CatalogEntry>[];
    final seen = <int>{};
    for (final raw in (page['results'] as List? ?? const [])) {
      final b = raw as Map<String, dynamic>;
      final formats = (b['formats'] as Map?)?.cast<String, dynamic>() ?? {};
      final hasEpub =
          formats.keys.any((k) => k.contains('epub'));
      if (!hasEpub) continue;
      final gid = b['id'] as int?;
      if (gid == null || !seen.add(gid)) continue;

      final subjects = [
        ...(b['subjects'] as List? ?? const []).map((s) => '$s'),
        ...(b['bookshelves'] as List? ?? const []).map((s) => '$s'),
      ];
      if (subjects.any(_unwanted.hasMatch)) continue;

      final languages =
          (b['languages'] as List? ?? const []).map((l) => '$l').toList();
      if (languages.isNotEmpty && !languages.contains('en')) continue;

      final authors = (b['authors'] as List? ?? const [])
          .map((a) => (a as Map)['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      // Gutenberg titles carry "$b" subtitle markers and hard newlines,
      // which otherwise render literally on the tile and are saved as the
      // book's name
      final title = (b['title'] ?? '')
          .toString()
          .replaceAll(r'$b', ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      // a title too long for a tile is usually a collected-works dump
      if (title.isEmpty || title.length > 80) continue;

      out.add(CatalogEntry(
        gid: gid,
        title: title,
        author: authors.isEmpty ? '' : _flipName(authors.first),
        genre: genreFromSubjects(subjects),
      ));
    }
    return out;
  }

  /// Two editions of the same book should not fill a row twice. Compared on
  /// a normalised title prefix, which is what the desktop does.
  static String dedupKey(String title) {
    final norm = title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        // catalogues write the article at either end: "The Wizard of Oz"
        // and "Wizard of Oz, The" are the same book
        .replaceAll(RegExp(r'^(the|a|an) '), '')
        .replaceAll(RegExp(r' (the|a|an)$'), '')
        .trim();
    return norm.length > 28 ? norm.substring(0, 28) : norm;
  }

  /// Gutenberg lists authors "Baum, L. Frank" — read it the human way.
  static String _flipName(String name) {
    final i = name.indexOf(',');
    if (i <= 0) return name;
    final last = name.substring(0, i).trim();
    final first = name.substring(i + 1).trim();
    if (first.isEmpty) return last;
    // drop trailing life dates — with the comma that introduces them, or
    // "Baum, L. Frank, 1856-1919" comes back as "L. Frank, Baum"
    var clean = first
        .replaceAll(RegExp(r',?\s*\d{1,4}\??\s*-\s*\d{0,4}\??\s*$'), '')
        .replaceAll(RegExp(r'[,\s]+$'), '');
    if (clean.isEmpty) return last;
    return '$clean $last'.trim();
  }

  /// Fetch a book's epub bytes.
  Future<List<int>?> download(CatalogEntry e) async {
    try {
      final r = await _client
          .get(Uri.parse(e.epubUrl), headers: _ua)
          .timeout(const Duration(seconds: 120));
      if (r.statusCode != 200) return null;
      // gutenberg.org answers a rate limit with an HTML page and status 200.
      // Without this check that page is filed as a book, reported as "on
      // your shelf", and only fails when it is opened — by which time the
      // reader has no idea why. An epub is a zip: it starts "PK".
      final bytes = r.bodyBytes;
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        return null;
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// The cover art, so a downloaded book keeps the picture it was chosen by.
  Future<List<int>?> fetchCover(CatalogEntry e) async {
    if (e.coverUrl.isEmpty) return null;
    try {
      final r = await _client
          .get(Uri.parse(e.coverUrl), headers: _ua)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || r.bodyBytes.isEmpty) return null;
      return r.bodyBytes;
    } catch (_) {
      return null; // a missing cover is a placeholder, not a failure
    }
  }

  /// A book's synopsis, for the preview sheet.
  Future<String> fetchSummary(int gid) async {
    final hit = _summaries[gid];
    if (hit != null) return hit;
    final page = await _fetch(Uri.parse('https://gutendex.com/books/$gid'));
    if (page == null) return '';
    final raw = page['summaries'];
    var text = raw is List && raw.isNotEmpty ? '${raw.first}' : '';
    // Gutendex appends its own provenance note to most summaries
    text = text.replaceAll(RegExp(r'\s*\(This is an automatically.*$'), '');
    if (text.length > 900) {
      text = '${text.substring(0, 900).trimRight()}…';
    }
    if (text.isNotEmpty) _summaries[gid] = text;
    return text;
  }

  final Map<int, String> _summaries = {};

  void close() => _client.close();
}
