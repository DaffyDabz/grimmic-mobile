/// Every voice the reader can choose from.
///
/// Piper publishes an index of its voices — 173 of them, across sixty-odd
/// languages — with the size and checksum of each file. That index is
/// bundled so the list works with no connection, and refreshed from the
/// network when there is one, so new voices appear without a new build.
library;

import 'dart:convert';

import '../kokoro/espeak_phonemizer.dart';

const String piperBaseUrl =
    'https://huggingface.co/rhasspy/piper-voices/resolve/main';

const String piperIndexUrl = '$piperBaseUrl/voices.json';

/// The language part of a Piper key like `en_GB-alan-medium`, in the shape
/// espeak names accents: `en-GB`.
String languageOf(String languageCode) =>
    languageCode.trim().replaceAll('_', '-');

/// Can this build say anything sensible in [languageCode]?
///
/// espeak's full tables are 18 MB and only the English part ships. A voice
/// in another language would be handed English phonemes and would read
/// French with an English mouth — confident nonsense, which is worse than
/// saying plainly that it cannot be done.
bool canPronounce(String languageCode) =>
    espeakVoiceFor(languageOf(languageCode)) != null;

/// One voice, as offered to the reader.
class VoiceInfo {
  const VoiceInfo({
    required this.key,
    required this.name,
    required this.languageCode,
    required this.languageName,
    required this.country,
    required this.quality,
    required this.modelPath,
    required this.configPath,
    required this.modelBytes,
    required this.modelMd5,
    required this.speakers,
  });

  /// e.g. en_GB-alan-medium
  final String key;

  /// e.g. alan
  final String name;

  /// e.g. en_GB
  final String languageCode;

  /// e.g. English
  final String languageName;

  /// e.g. Great Britain
  final String country;

  /// low, medium or high — bigger is better and slower.
  final String quality;

  final String modelPath;
  final String configPath;
  final int modelBytes;
  final String modelMd5;

  /// Some voices carry several speakers in one model.
  final int speakers;

  String get modelUrl => '$piperBaseUrl/$modelPath';
  String get configUrl => '$piperBaseUrl/$configPath';

  /// "English (Great Britain)"
  String get languageLabel =>
      country.isEmpty ? languageName : '$languageName ($country)';

  /// "alan · medium · 60 MB"
  String get summary =>
      '$name · $quality · ${(modelBytes / 1024 / 1024).round()} MB';

  bool get isEnglish => languageCode.startsWith('en');
}

class VoiceCatalogue {
  const VoiceCatalogue(this.voices);

  final List<VoiceInfo> voices;

  /// Parse Piper's own index. Anything malformed is skipped rather than
  /// taking the whole list down — one bad entry must not empty the picker.
  factory VoiceCatalogue.fromJson(String source) {
    final out = <VoiceInfo>[];
    final raw = jsonDecode(source);
    if (raw is! Map) return const VoiceCatalogue([]);

    for (final entry in raw.entries) {
      try {
        final v = entry.value;
        if (v is! Map) continue;
        final lang = (v['language'] ?? const {}) as Map;
        final files = (v['files'] ?? const {}) as Map;

        String modelPath = '', configPath = '';
        var bytes = 0;
        var md5 = '';
        for (final f in files.entries) {
          final path = '${f.key}';
          if (path.endsWith('.onnx')) {
            modelPath = path;
            final meta = f.value;
            if (meta is Map) {
              bytes = (meta['size_bytes'] as num?)?.toInt() ?? 0;
              md5 = '${meta['md5_digest'] ?? ''}';
            }
          } else if (path.endsWith('.onnx.json')) {
            configPath = path;
          }
        }
        if (modelPath.isEmpty || configPath.isEmpty) continue;

        out.add(VoiceInfo(
          key: '${v['key'] ?? entry.key}',
          name: '${v['name'] ?? ''}',
          languageCode: '${lang['code'] ?? ''}',
          languageName: '${lang['name_english'] ?? ''}',
          country: '${lang['country_english'] ?? ''}',
          quality: '${v['quality'] ?? ''}',
          modelPath: modelPath,
          configPath: configPath,
          modelBytes: bytes,
          modelMd5: md5,
          speakers: (v['num_speakers'] as num?)?.toInt() ?? 1,
        ));
      } catch (_) {
        continue;
      }
    }

    // English first, then by language, then by name: the reader is far more
    // likely to want their own language than an alphabetical tour of them.
    out.sort((a, b) {
      if (a.isEnglish != b.isEnglish) return a.isEnglish ? -1 : 1;
      final byLang = a.languageLabel.compareTo(b.languageLabel);
      if (byLang != 0) return byLang;
      final byName = a.name.compareTo(b.name);
      return byName != 0 ? byName : a.quality.compareTo(b.quality);
    });
    return VoiceCatalogue(out);
  }

  VoiceInfo? byKey(String key) {
    for (final v in voices) {
      if (v.key == key) return v;
    }
    return null;
  }

  /// The languages on offer, in the order the voices are listed.
  List<String> get languages {
    final seen = <String>{};
    final out = <String>[];
    for (final v in voices) {
      if (seen.add(v.languageLabel)) out.add(v.languageLabel);
    }
    return out;
  }

  List<VoiceInfo> forLanguage(String label) =>
      voices.where((v) => v.languageLabel == label).toList();

  /// What a fresh install should offer to read in.
  static const String defaultVoiceKey = 'en_GB-alan-medium';
}

/// The Kokoro voice, offered alongside the Piper ones.
///
/// It is not a Piper voice and does not come from the same index, so it is
/// described here by hand. It is kept on offer despite measuring 3.7x
/// slower than real time on a mid-range tablet, because on a fast phone it
/// is quick and it is the voice the desktop reads in.
const VoiceInfo kokoroVoice = VoiceInfo(
  key: kokoroVoiceKey,
  name: 'bm_lewis (Kokoro)',
  languageCode: 'en_GB',
  languageName: 'English',
  country: 'Great Britain',
  quality: 'high',
  modelPath: '',
  configPath: '',
  modelBytes: 325532387,
  modelMd5: '',
  speakers: 1,
);

const String kokoroVoiceKey = 'kokoro-bm_lewis';

bool isKokoro(String voiceKey) => voiceKey == kokoroVoiceKey;
