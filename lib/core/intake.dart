/// Books arriving from somewhere else.
///
/// The manifest says Grimmic opens epubs and accepts shares. Until this
/// existed nothing read the incoming intent, so tapping an epub in Files
/// opened the app on the shelf and the book was silently dropped — the
/// worst kind of broken promise, because it looks like it worked.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'loaders.dart';
import 'store.dart';

class IncomingBook {
  const IncomingBook(this.name, this.bytes, {this.error = ''});
  final String name;
  final Uint8List bytes;

  /// Why it could not be read, if it could not. A book that disappears
  /// without a word is the failure this whole path exists to fix, so the
  /// reason travels with it.
  final String error;

  bool get isReadable => error.isEmpty && bytes.isNotEmpty;

  /// '.epub', '.txt' — lower case, with the dot.
  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot).toLowerCase();
  }

  /// The filename with its extension off, as a title to fall back on.
  String get titleFromName {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    return stem.replaceAll('_', ' ').trim();
  }
}

const _channel = MethodChannel('grimmic/intake');

/// Collect the book another app handed us, if there is one. Once only —
/// asking again returns null until the next share.
///
/// Replaceable so tests do not need a platform channel.
Future<IncomingBook?> Function() takeIncomingBook = _takeFromPlatform;

Future<IncomingBook?> _takeFromPlatform() async {
  try {
    final raw = await _channel.invokeMapMethod<String, dynamic>('take');
    if (raw == null) return null;
    final bytes = raw['bytes'];
    final name = raw['name'];
    final error = raw['error'];
    final called = name is String && name.isNotEmpty ? name : 'book.epub';
    if (error is String && error.isNotEmpty) {
      return IncomingBook(called, Uint8List(0), error: error);
    }
    if (bytes is! Uint8List || bytes.isEmpty) return null;
    return IncomingBook(called, bytes);
  } on MissingPluginException {
    return null; // not Android, or an older build of the host
  } catch (e) {
    debugPrint('could not take the incoming book: $e');
    return null;
  }
}

/// The formats the reader can actually open. Anything else is refused with
/// a word rather than added and then found to be unreadable.
const readableExtensions = {'.epub', '.txt', '.md', '.markdown', '.cbz'};

/// Put [book] on the shelf and return it, or null if it is not a kind of
/// file this app can read.
Future<Book?> shelveIncoming(Library library, IncomingBook book) async {
  if (!book.isReadable) return null;
  final ext = book.extension;
  if (!readableExtensions.contains(ext)) return null;

  // Ask the book what it is called before falling back to the filename it
  // happened to arrive under. There is no rename in the app, so "SharedTest"
  // instead of "The Wonderful Wizard of Oz" would be permanent.
  final meta =
      ext == '.epub' ? readEpubMetaBytes(book.bytes) : const BookMeta();
  final fallback =
      book.titleFromName.isEmpty ? 'Untitled' : book.titleFromName;

  return library.addBookBytes(
    book.bytes,
    ext: ext,
    title: meta.title.isNotEmpty ? meta.title : fallback,
    author: meta.author,
    source: book.name,
  );
}

/// The folder books can simply be copied into from a computer.
///
/// Adding a book used to need somebody at the tablet with the file picker,
/// once per batch — fine for one book, and a chore for ten copied over a
/// cable for a child. This is the app's own folder on shared storage, the
/// one place a computer can write and the app can read without a
/// permission. Null where there is no such folder.
///
/// Replaceable so tests do not need a platform channel.
Future<String?> Function() inboxFolder = _inboxFromPlatform;

Future<String?> _inboxFromPlatform() async {
  try {
    return await _channel.invokeMethod<String>('inbox');
  } on MissingPluginException {
    return null; // not Android, or an older build of the host
  } catch (e) {
    debugPrint('no inbox folder: $e');
    return null;
  }
}

/// Shelve whatever is waiting in the inbox. Answers how many books were
/// added or brought up to date.
///
/// The files are left where they are: a book copied there again under the
/// same name is a newer copy of the same book, and the only way to know it
/// is the same book is that the first one is still there to compare.
Future<int> collectInbox(Library library) async {
  final path = await inboxFolder();
  if (path == null) return 0;
  final List<File> waiting;
  try {
    final dir = Directory(path);
    if (!dir.existsSync()) return 0;
    waiting = [
      for (final f in dir.listSync(recursive: true))
        if (f is File &&
            readableExtensions.contains(p.extension(f.path).toLowerCase()))
          f,
    ]..sort((a, b) => a.path.compareTo(b.path));
  } catch (_) {
    return 0;
  }

  var changed = 0;
  for (final f in waiting) {
    try {
      final name = p.basename(f.path).toLowerCase();
      Book? mine;
      // By name, wherever the shelf's copy came from: a book added by hand
      // through the picker and then sent again from the computer is still
      // one book, and the shelf already counts a matching name as "have it".
      for (final b in library.books) {
        if (b.source == f.path ||
            p.basename(b.source).toLowerCase() == name) {
          mine = b;
          break;
        }
      }
      if (mine != null) {
        // The same book, sent again. Take the new copy in place, so the
        // card, the place and the bookmarks all stay.
        final held = File(library.bookPath(mine));
        if (held.existsSync() && held.lengthSync() == f.lengthSync()) continue;
        f.copySync(held.path);
        changed++;
        continue;
      }
      if (library.alreadyHave(f)) continue;
      await library.addBook(f);
      changed++;
    } catch (e) {
      // one unreadable file must not stop the rest arriving
      debugPrint('could not take ${f.path} from the inbox: $e');
    }
  }
  return changed;
}
