/// Manga and comics: the pages inside a CBZ.
///
/// A manga volume is pictures, not prose — no sentences to speak, no
/// words to follow, no font to size. So it skips the whole textproc
/// pipeline and is read page by page instead.
///
/// A CBZ is a zip of page images. The epub path reads its zip by
/// slurping the entire file into memory, which is fine for a 1 MB book
/// and ruinous for a 200-page volume: One Piece v1 is 62 MB, and
/// decoding all of it to reach page one would stall for seconds and
/// risk the app being killed for memory. So this opens the zip ONCE and
/// reads single pages out of it on demand, keeping a few nearby pages
/// in hand for the turn.
library;

import 'dart:typed_data';

import 'package:archive/archive_io.dart';

/// What a page image can be called.
const mangaPageExtensions = {
  '.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.avif',
};

/// Zip junk that is not a page: macOS resource forks, Windows leavings.
bool _isJunk(String name) {
  final base = name.split('/').last;
  return name.startsWith('__MACOSX/') ||
      name.contains('/__MACOSX/') ||
      base.startsWith('.') ||
      base == 'Thumbs.db' ||
      base == 'desktop.ini';
}

bool isMangaPage(String name) {
  if (name.endsWith('/') || _isJunk(name)) return false;
  final dot = name.lastIndexOf('.');
  if (dot < 0) return false;
  return mangaPageExtensions.contains(name.substring(dot).toLowerCase());
}

/// Sort so that page 9 comes before page 10.
///
/// A plain string sort reads '10' as less than '9' and shuffles the
/// whole volume, which is the classic way a comic reader gets the story
/// out of order.
int compareNatural(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  var i = 0, j = 0;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i), cy = y.codeUnitAt(j);
    final dx = cx >= 0x30 && cx <= 0x39, dy = cy >= 0x30 && cy <= 0x39;
    if (dx && dy) {
      var si = i, sj = j;
      while (i < x.length && x.codeUnitAt(i) >= 0x30 &&
          x.codeUnitAt(i) <= 0x39) {
        i++;
      }
      while (j < y.length && y.codeUnitAt(j) >= 0x30 &&
          y.codeUnitAt(j) <= 0x39) {
        j++;
      }
      final nx = int.parse(x.substring(si, i));
      final ny = int.parse(y.substring(sj, j));
      if (nx != ny) return nx.compareTo(ny);
    } else {
      if (cx != cy) return cx.compareTo(cy);
      i++;
      j++;
    }
  }
  return (x.length - i).compareTo(y.length - j);
}

/// An open manga volume: its page list, and its pages on demand.
class MangaBook {
  MangaBook._(this._archive, this.pages);

  /// Open the CBZ at [path]. Throws if it is not a readable zip.
  ///
  /// Nothing is decompressed here beyond the zip's own directory, so
  /// this is fast however large the volume is.
  factory MangaBook.open(String path) {
    // A file that is not a zip at all decodes to an EMPTY archive rather
    // than raising, so a truncated download would be reported as a comic
    // with no pages in it. A zip starts "PK".
    final head = InputFileStream(path);
    final magic = head.readBytes(2).toUint8List();
    head.closeSync();
    if (magic.length < 2 || magic[0] != 0x50 || magic[1] != 0x4B) {
      throw const FormatException('not a zip: a CBZ starts "PK"');
    }

    final archive = ZipDecoder().decodeStream(InputFileStream(path));
    final names = <String>[];
    for (final f in archive.files) {
      if (f.isFile && isMangaPage(f.name)) names.add(f.name);
    }
    names.sort(compareNatural);
    return MangaBook._(archive, List.unmodifiable(names));
  }

  final Archive _archive;

  /// Page image names, in reading order.
  final List<String> pages;

  int get length => pages.length;
  bool get isEmpty => pages.isEmpty;

  // A turned page is usually followed by the next one, so a handful of
  // recent pages is worth keeping; a whole volume is not.
  static const _keep = 5;
  final Map<int, Uint8List> _cache = {};
  final List<int> _order = [];
  bool _closed = false;

  /// The image bytes of page [i], or null if there is no such page.
  Uint8List? page(int i) {
    if (_closed || i < 0 || i >= pages.length) return null;
    final got = _cache[i];
    if (got != null) {
      _order.remove(i);
      _order.add(i);
      return got;
    }
    final f = _archive.find(pages[i]);
    final bytes = f?.readBytes();
    if (bytes == null) return null;
    _cache[i] = bytes;
    _order.add(i);
    while (_order.length > _keep) {
      _cache.remove(_order.removeAt(0));
    }
    return bytes;
  }

  /// Read [i] and the pages either side, so a turn has them already.
  void warm(int i) {
    for (final n in [i, i + 1, i - 1, i + 2]) {
      page(n);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _cache.clear();
    _order.clear();
    try {
      _archive.clearSync();
    } catch (_) {
      // a closed handle is what we wanted anyway
    }
  }
}

/// How many pages a CBZ holds, without keeping it open.
int mangaPageCount(String path) {
  final b = MangaBook.open(path);
  try {
    return b.length;
  } finally {
    b.close();
  }
}

/// The first page, for the shelf's cover. Null if it cannot be read.
Uint8List? mangaCover(String path) {
  try {
    final b = MangaBook.open(path);
    try {
      return b.page(0);
    } finally {
      b.close();
    }
  } catch (_) {
    return null;
  }
}
