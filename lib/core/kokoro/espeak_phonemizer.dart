/// The [Phonemizer] the Kokoro voice runs on.
///
/// espeak-ng needs a real directory on disk, not a Flutter asset bundle, so
/// its tables are unpacked once into the app's own storage. They are the
/// trimmed British-English set — 829 KB of the 18 MB espeak ships — proved
/// to phonemize all fifteen fixture sentences identically to the full set.
library;

import 'dart:io';

import 'package:espeak_ffi/espeak_ffi.dart';
import 'package:espeak_ffi/punctuation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'kokoro_tts.dart';

/// The files that make up the trimmed data set.
///
/// espeak's full tables are 18 MB; this is the English part, at under a
/// megabyte. The accent files are a few hundred bytes each and all share
/// one dictionary, so every English accent espeak knows costs almost
/// nothing — see [espeakVoiceFor].
const List<String> espeakDataFiles = [
  'phondata',
  'phonindex',
  'phontab',
  'phondata-manifest',
  'intonations',
  'en_dict',
  'lang/gmw/en',
  'lang/gmw/en-US',
  'lang/gmw/en-029',
  'lang/gmw/en-GB-scotland',
  'lang/gmw/en-GB-x-gbclan',
  'lang/gmw/en-GB-x-gbcwmd',
  'lang/gmw/en-GB-x-rp',
];

/// espeak's own name for the accent a voice asks for, or null when this
/// build has no tables for it.
///
/// Voices name their accent in their own way — "en-us", "en_US", "en-gb",
/// plain "en" — and espeak wants a path into its data directory. Getting
/// this wrong is silent: `espeak_SetVoiceByName` returns an error nobody
/// reads and simply keeps the voice it already had, which is how every
/// voice in the app came to speak with the same British mouth.
String? espeakVoiceFor(String? accent) {
  final want = (accent ?? '').trim().toLowerCase().replaceAll('_', '-');
  if (want.isEmpty) return _britishEnglish;
  const known = {
    'en': _britishEnglish,
    'en-gb': _britishEnglish,
    'en-gb-x-rp': 'gmw/en-GB-x-rp',
    'en-rp': 'gmw/en-GB-x-rp',
    'en-us': 'gmw/en-US',
    'en-029': 'gmw/en-029',
    'en-gb-scotland': 'gmw/en-GB-scotland',
    'en-sc': 'gmw/en-GB-scotland',
    'en-gb-x-gbclan': 'gmw/en-GB-x-gbclan',
    'en-gb-x-gbcwmd': 'gmw/en-GB-x-gbcwmd',
  };
  // already an espeak path, from a caller that knew what it wanted
  if (want.startsWith('gmw/')) return accent!.trim();
  final hit = known[want];
  if (hit != null) return hit;
  // any other English is better served by British English than by nothing
  if (want.startsWith('en')) return _britishEnglish;
  // and a language this build has no dictionary for cannot be spoken at
  // all — pretending otherwise produces confident nonsense
  return null;
}

const String _britishEnglish = 'gmw/en';

const String _assetRoot = 'assets/tts/espeak-data/espeak-ng-data';

class EspeakPhonemizer implements Phonemizer {
  EspeakPhonemizer(this.supportDir, {Espeak? espeak})
      : _espeak = espeak ?? Espeak.open();

  /// Somewhere private and writable — the tables are unpacked here.
  final Directory supportDir;
  final Espeak _espeak;

  Directory get dataParent => Directory(p.join(supportDir.path, 'espeak'));
  Directory get dataDir =>
      Directory(p.join(dataParent.path, 'espeak-ng-data'));

  bool _ready = false;

  @override
  Future<void> load() async {
    if (_ready) return;
    if (!_espeak.isAvailable) {
      throw const EspeakException('this build has no espeak in it');
    }
    await _unpack();
    _espeak.start(dataParent.path);
    // espeak's own name for British English. "en-gb" is NOT a voice name:
    // it is rejected and the previous voice silently stays in place.
    _espeak.setVoice(_britishEnglish);
    _current = _britishEnglish;
    _ready = true;
  }

  /// The accent espeak is set to right now.
  ///
  /// STATIC because espeak's selected voice is one global thing in the
  /// native library, not one per wrapper. Two engines each believing they
  /// had set it would be one of them quietly speaking in the other's
  /// accent.
  static String _current = _britishEnglish;

  /// Copy the tables out of the asset bundle, once.
  Future<void> _unpack() async {
    for (final name in espeakDataFiles) {
      final target = File(p.join(dataDir.path, name));
      if (target.existsSync() && target.lengthSync() > 0) continue;
      final bytes = await rootBundle.load('$_assetRoot/$name');
      target.parent.createSync(recursive: true);
      target.writeAsBytesSync(bytes.buffer
          .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    }
  }

  @override
  Future<String> phonemize(String text, {String lang = 'en-gb'}) async {
    if (!_ready) await load();
    // The accent was worked out per voice and then thrown away, so an
    // American voice was fed British vowels — "dance", "path", every r.
    final want = espeakVoiceFor(lang);
    if (want == null) {
      throw EspeakException(
          'this build has no pronunciation tables for "$lang"');
    }
    if (want != _current) {
      _espeak.setVoice(want);
      _current = want;
    }
    // espeak drops punctuation; Kokoro needs it back, and needs the text
    // split at the marks the way the training pipeline split it
    return phonemizePreservingPunctuation(text, _espeak.phonemize);
  }
}
