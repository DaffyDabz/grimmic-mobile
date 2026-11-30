/// The whole of Project Gutenberg, by letter, from the app's own assets.
///
/// The API this app uses everywhere else cannot do this. Gutendex's `sort`
/// takes `ascending`/`descending` — which is Project Gutenberg ID order,
/// not alphabetical — and `popular`, and it ignores parameters it does not
/// recognise, so a guess like `ordering=title` returns the default order
/// wearing the right clothes. There is no prefix filter either: `search=a`
/// matches the letter anywhere in a title OR an author.
///
/// So the alphabet is baked in. `tool/gen_az_index.py` builds one gzipped
/// chunk per letter from Gutenberg's own catalogue feed; a letter is read
/// and decompressed the first time it is asked for, and kept after that.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import 'catalog.dart';

class AzIndex {
  AzIndex._();

  static const _dir = 'assets/catalog/az';

  /// Letter -> how many books are filed under it. Read once.
  static Map<String, int>? _counts;

  /// The letters that have been opened, kept so going back to one is free.
  static final Map<String, List<CatalogEntry>> _open = {};

  static Map<String, String> _files = const {};

  /// Which letters there are, and how many books each holds.
  static Future<Map<String, int>> letters() async {
    if (_counts != null) return _counts!;
    try {
      final raw = await rootBundle.loadString('$_dir/index.json');
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final byLetter = j['letters'] as Map<String, dynamic>;
      _counts = {
        for (final e in byLetter.entries)
          e.key: ((e.value as Map)['count'] as num).toInt(),
      };
      _files = {
        for (final e in byLetter.entries)
          e.key: (e.value as Map)['file'] as String,
      };
    } catch (_) {
      // no index bundled: the browser says so rather than showing nothing
      _counts = const {};
      _files = const {};
    }
    return _counts!;
  }

  /// How many books the index holds in total.
  static Future<int> total() async {
    final l = await letters();
    return l.values.fold<int>(0, (a, b) => a + b);
  }

  /// Every book filed under [letter], already in reading order.
  static Future<List<CatalogEntry>> books(String letter) async {
    final held = _open[letter];
    if (held != null) return held;
    await letters();
    final file = _files[letter];
    if (file == null) return const [];
    try {
      final gz = await rootBundle.load('$_dir/$file');
      final bytes = gzip.decode(gz.buffer
          .asUint8List(gz.offsetInBytes, gz.lengthInBytes));
      final list = jsonDecode(utf8.decode(bytes)) as List<dynamic>;
      final out = [
        for (final b in list)
          CatalogEntry(
            gid: (b[0] as num).toInt(),
            title: b[1] as String,
            author: b[2] as String,
          ),
      ];
      _open[letter] = out;
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Forget what has been opened. For tests, and for a device under
  /// memory pressure — S alone is five thousand books.
  static void forget() {
    _open.clear();
    _counts = null;
    _files = const {};
  }
}
