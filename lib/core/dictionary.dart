/// Word lookup, ported from the desktop's Define popup: the free
/// dictionaryapi.dev, formatted the same way and cached to disk so a word you
/// have looked up once works offline forever after.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Fetch a URL's body, or null if the word simply is not in the dictionary.
/// Throws for anything else, which reads as "unavailable".
typedef DictFetcher = Future<String?> Function(String url);

Future<String?> _httpFetch(String url) async {
  final r = await http
      .get(Uri.parse(url), headers: {'User-Agent': 'Grimmic/1.0'})
      .timeout(const Duration(seconds: 8));
  if (r.statusCode == 404) return null;
  if (r.statusCode != 200) throw HttpException('${r.statusCode}');
  return r.body;
}

const String noDefinition = 'No definition found.';
const String offline = 'Dictionary unavailable (no connection).';

class Dictionary {
  Dictionary(this.root, {DictFetcher? fetcher})
      : _fetch = fetcher ?? _httpFetch;

  final Directory root;
  final DictFetcher _fetch;
  Map<String, String>? _cache;

  File get cacheFile => File(p.join(root.path, 'dict_cache.json'));

  /// A dictionary-worthy selection: one or two words, letters only.
  /// Empty means "do not offer Define".
  static String cleanWord(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.length > 40) return '';
    if (s.split(RegExp(r'\s+')).length > 2) return '';
    final word = s
        .replaceAll(RegExp(r"[^A-Za-z'\- ]"), '')
        .replaceAll(RegExp(r"^[ '\-]+"), '')
        .replaceAll(RegExp(r"[ '\-]+$"), '');
    return RegExp(r'[A-Za-z]{2}').hasMatch(word) ? word : '';
  }

  void _loadCache() {
    if (_cache != null) return;
    try {
      final raw = jsonDecode(cacheFile.readAsStringSync());
      _cache = raw is Map
          ? raw.map((k, v) => MapEntry('$k', '$v'))
          : <String, String>{};
    } catch (_) {
      _cache = <String, String>{};
    }
  }

  /// The definition text for [word], as the desktop lays it out.
  Future<String> define(String word) => _define(word.toLowerCase(), true);

  Future<String> _define(String key, bool mayRetryBase) async {
    _loadCache();
    final hit = _cache![key];
    if (hit != null) return hit;

    String? body;
    try {
      body = await _fetch(
          'https://api.dictionaryapi.dev/api/v2/entries/en/'
          '${Uri.encodeComponent(key)}');
    } catch (_) {
      return offline;
    }

    final lines = body == null ? const <String>[] : _format(body);

    if (lines.isEmpty) {
      // contractions rarely have entries — the base word usually does
      final base = mayRetryBase ? _baseWord(key) : null;
      if (base != null) return _define(base, false);
      return noDefinition;
    }

    final text = lines.join('\n');
    // only cache real answers, so a flaky lookup is not remembered as a miss
    _cache![key] = text;
    if (_cache!.length > 2000) _cache!.clear();
    try {
      cacheFile.writeAsStringSync(jsonEncode(_cache));
    } catch (_) {}
    return text;
  }

  static List<String> _format(String body) {
    dynamic data;
    try {
      data = jsonDecode(body);
    } catch (_) {
      return const [];
    }
    if (data is! List) return const [];
    final lines = <String>[];
    for (final entry in data.take(1)) {
      if (entry is! Map) continue;
      final phon = '${entry['phonetic'] ?? ''}';
      if (phon.isNotEmpty) lines.add(phon);
      final meanings = entry['meanings'];
      if (meanings is! List) continue;
      for (final meaning in meanings.take(3)) {
        if (meaning is! Map) continue;
        final pos = '${meaning['partOfSpeech'] ?? ''}';
        final defs = meaning['definitions'];
        if (defs is! List) continue;
        var i = 0;
        for (final d in defs.take(2)) {
          final txt = d is Map ? '${d['definition'] ?? ''}'.trim() : '';
          if (txt.isNotEmpty) {
            final tag = i == 0 && pos.isNotEmpty ? '($pos) ' : '     ';
            lines.add('$tag$txt');
          }
          i++;
        }
      }
    }
    return lines;
  }

  /// Stripping "n't" is right for do/is/could and wrong for exactly these,
  /// where the contraction eats part of the stem.
  static const Map<String, String> _irregular = {
    "can't": 'can',
    "won't": 'will',
    "shan't": 'shall',
  };

  static String? _baseWord(String key) {
    final odd = _irregular[key];
    if (odd != null) return odd;
    if (!key.contains("'")) return null;
    final base = key.endsWith("n't")
        ? key.substring(0, key.length - 3)
        : key.split("'").first;
    if (base.isEmpty || base == key) return null;
    return base;
  }
}
