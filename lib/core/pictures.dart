/// The pictures inside an epub, and where in the text each one belongs.
///
/// The loader keeps words and throws the markup away, which is right for a
/// voice and wrong for a child: a picture book read aloud with no pictures
/// is half a book. The text pipeline is left exactly as it is — its
/// character offsets are a contract with every saved place and highlight —
/// and the pictures are found in a second pass over the same files.
///
/// A picture is tied to the text by the words that FOLLOW it in the book.
/// Those words survive the loader whatever else it trims, so they can be
/// looked up in the finished document; an offset counted in the markup
/// could not.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:path/path.dart' as p;

/// One picture: the file inside the zip, and the place it was printed.
class BookPicture {
  BookPicture(this.name, this.after, {this.offset = 0});

  /// Path inside the epub's zip.
  final String name;

  /// The words printed straight after it, lower-cased, letters and digits
  /// only. Empty for a picture at the very end of the book.
  final List<String> after;

  /// Where it sits in the document's display text. Set by [placePictures].
  int offset;
}

/// Smaller than this is an ornament: a rule, a flourish, a drop cap.
const _smallestPicture = 6000;

/// The same file used more often than this is decoration, not a picture.
const _mostRepeats = 3;

/// How many following words tie a picture to its place.
const _tieWords = 6;

const _pictureExtensions = {'.jpg', '.jpeg', '.png', '.gif', '.webp'};

final _notWord = RegExp(r'[^a-z0-9]+');

List<String> _wordsOf(String text) => [
      for (final w in text.toLowerCase().split(_notWord))
        if (w.isNotEmpty) w,
    ];

Archive _open(String path) {
  // A file that is not a zip decodes to an EMPTY archive rather than
  // raising. A zip starts "PK".
  final head = InputFileStream(path);
  final magic = head.readBytes(2).toUint8List();
  head.closeSync();
  if (magic.length < 2 || magic[0] != 0x50 || magic[1] != 0x4B) {
    throw const FormatException('not a zip');
  }
  return ZipDecoder().decodeStream(InputFileStream(path));
}

/// Every picture in the epub at [path], in reading order, not yet placed.
///
/// Reads the markup of the whole book, so it belongs on a background
/// isolate. Returns nothing rather than throwing: a book that cannot show
/// its pictures can still be read.
List<BookPicture> findPictures(String path) {
  final Archive archive;
  try {
    archive = _open(path);
  } catch (_) {
    return const [];
  }
  try {
    return _find(archive);
  } catch (_) {
    return const [];
  } finally {
    try {
      archive.clearSync();
    } catch (_) {}
  }
}

List<BookPicture> _find(Archive archive) {
  final files = <String, ArchiveFile>{};
  for (final f in archive.files) {
    if (f.isFile) files[f.name] = f;
  }
  String? decode(String name) {
    final bytes = files[name]?.readBytes();
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  String? opfPath;
  final container = decode('META-INF/container.xml');
  if (container != null) {
    opfPath =
        RegExp(r'full-path\s*=\s*"([^"]+)"').firstMatch(container)?.group(1);
  }
  opfPath ??= files.keys.firstWhere((k) => k.toLowerCase().endsWith('.opf'),
      orElse: () => '');
  final opf = opfPath.isEmpty ? null : decode(opfPath);
  if (opf == null) return const [];
  final base = p.url.dirname(opfPath);
  final package = html.parse(opf);

  // Flat tag queries, as in loadEpub: the OPF is XML read by an HTML parser.
  final manifest = <String, String>{};
  for (final item in package.querySelectorAll('item')) {
    final id = item.attributes['id'];
    final href = item.attributes['href'];
    if (id != null && href != null) manifest[id] = href;
  }
  final hrefs = <String>[
    for (final ref in package.querySelectorAll('itemref'))
      if (manifest[ref.attributes['idref']] != null)
        manifest[ref.attributes['idref']]!,
  ];

  // One pass over the whole book: its words in order, and for each picture
  // how many words came before it.
  final words = <String>[];
  final found = <(String, int)>[];
  for (final href in hrefs) {
    final clean = Uri.decodeFull(href.split('#').first);
    final full = base.isEmpty || base == '.'
        ? clean
        : p.url.normalize('$base/$clean');
    final content = decode(full);
    if (content == null) continue;
    final here = p.url.dirname(full);

    void walk(dom.Node node) {
      if (node is dom.Text) {
        words.addAll(_wordsOf(node.text));
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName ?? '';
      if (tag == 'script' || tag == 'style' || tag == 'head') return;
      if (tag == 'img' || tag == 'image') {
        final src = node.attributes['src'] ??
            node.attributes['xlink:href'] ??
            node.attributes['href'];
        if (src != null && !src.startsWith('data:')) {
          String name;
          try {
            name = Uri.decodeFull(src.split('#').first);
          } catch (_) {
            name = src;
          }
          name = here.isEmpty || here == '.'
              ? p.url.normalize(name)
              : p.url.normalize('$here/$name');
          final f = files[name];
          if (f != null &&
              f.size >= _smallestPicture &&
              _pictureExtensions.contains(p.url.extension(name).toLowerCase())) {
            found.add((name, words.length));
          }
        }
      }
      for (final child in node.nodes) {
        walk(child);
      }
    }

    final page = html.parse(content);
    walk(page.body ?? page.documentElement!);
  }

  final uses = <String, int>{};
  for (final (name, _) in found) {
    uses[name] = (uses[name] ?? 0) + 1;
  }
  return [
    for (final (name, at) in found)
      if (uses[name]! <= _mostRepeats)
        BookPicture(
            name,
            words.sublist(
                at, at + _tieWords > words.length ? words.length : at + _tieWords)),
  ];
}

/// Give each picture its [BookPicture.offset] in [display].
///
/// The pictures are in reading order and so are the words, so each search
/// starts where the last one ended. A picture whose words are not there —
/// the cover, or anything on a page the loader trimmed — stays with the
/// picture before it.
List<BookPicture> placePictures(List<BookPicture> pictures, String display) {
  if (pictures.isEmpty) return pictures;
  final words = <String>[];
  final starts = <int>[];
  for (final m in RegExp(r'[A-Za-z0-9]+').allMatches(display)) {
    words.add(m.group(0)!.toLowerCase());
    starts.add(m.start);
  }

  int seek(List<String> tie, int from) {
    final first = tie.first;
    for (var i = from; i + tie.length <= words.length; i++) {
      if (words[i] != first) continue;
      var k = 1;
      while (k < tie.length && words[i + k] == tie[k]) {
        k++;
      }
      if (k == tie.length) return i;
    }
    return -1;
  }

  var cursor = 0;
  var last = 0;
  for (final pic in pictures) {
    var at = -1;
    if (pic.after.length >= 4) {
      at = seek(pic.after, cursor);
      // The loader joins and trims; four words in a row is still a place.
      if (at < 0) at = seek(pic.after.sublist(0, 4), cursor);
    }
    if (at >= 0) {
      cursor = at;
      last = starts[at];
    }
    pic.offset = last;
  }
  return pictures;
}

/// Which picture belongs to [offset]: the last one printed at or before it.
/// -1 when the book has not reached its first picture.
int pictureAt(List<BookPicture> pictures, int offset) {
  var lo = 0, hi = pictures.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (pictures[mid].offset <= offset) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo - 1;
}

/// The picture files of one open book, read on demand.
///
/// An illustrated epub can be sixty megabytes of images, so single pictures
/// are pulled out as they are needed, the way a comic's pages are. The file
/// is opened for each one and let go again: a book held open could not be
/// replaced by a newer copy of itself while it was being read.
class PictureShelf {
  PictureShelf._(this._path);

  /// Throws if the book is not a readable zip.
  factory PictureShelf.open(String path) {
    _open(path).clearSync();
    return PictureShelf._(path);
  }

  final String _path;

  static const _keep = 4;
  final Map<String, Uint8List> _cache = {};
  bool _closed = false;

  Uint8List? bytes(String name) {
    if (_closed) return null;
    final got = _cache.remove(name);
    if (got != null) {
      _cache[name] = got;
      return got;
    }
    Uint8List? bytes;
    try {
      final archive = _open(_path);
      try {
        bytes = archive.find(name)?.readBytes();
      } finally {
        archive.clearSync();
      }
    } catch (_) {
      return null;
    }
    if (bytes == null) return null;
    _cache[name] = bytes;
    while (_cache.length > _keep) {
      _cache.remove(_cache.keys.first);
    }
    return bytes;
  }

  void close() {
    _closed = true;
    _cache.clear();
  }
}
