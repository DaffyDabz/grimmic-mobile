/// Voices that carry more than one narrator.
///
/// Several of the best Piper voices are multi-speaker — libritts_r holds
/// nine hundred narrators trained on read audiobooks in a single file —
/// and they take a speaker id as an extra model input. Without one they
/// refuse to run at all, which is why none of them could be used.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/piper.dart';
import 'package:grimmic/core/voice/catalogue.dart';

String _config({int? speakers}) => jsonEncode({
      'audio': {'sample_rate': 22050},
      'espeak': {'voice': 'en-gb'},
      'inference': {'noise_scale': 0.667, 'length_scale': 1, 'noise_w': 0.8},
      if (speakers != null) 'num_speakers': speakers,
      'phoneme_id_map': {
        '_': [0],
        '^': [1],
        r'$': [2],
        'a': [10],
      },
    });

void main() {
  group('reading a voice config', () {
    test('a single-speaker voice says so', () {
      final c = PiperVoiceConfig.fromJson(_config(speakers: 1));
      expect(c.speakers, 1);
      expect(c.hasManyVoices, isFalse);
    });

    test('a multi-speaker voice carries its count', () {
      final c = PiperVoiceConfig.fromJson(_config(speakers: 904));
      expect(c.speakers, 904);
      expect(c.hasManyVoices, isTrue);
    });

    test('a config with no count at all is one voice, not none', () {
      final c = PiperVoiceConfig.fromJson(_config());
      expect(c.speakers, 1);
      expect(c.hasManyVoices, isFalse);
    });
  });

  group('the index the app ships', () {
    late VoiceCatalogue catalogue;

    setUpAll(() {
      catalogue = VoiceCatalogue.fromJson(
          File('assets/tts/piper-voices.json').readAsStringSync());
    });

    test('multi-speaker voices are there, and their counts survive parsing',
        () {
      final many = {
        for (final v in catalogue.voices)
          if (v.speakers > 1) v.key: v.speakers
      };
      expect(many, isNotEmpty,
          reason: 'the index lists multi-speaker voices; none seen means the '
              'count is not being read');
      expect(many.values.reduce((a, b) => a > b ? a : b), greaterThan(100),
          reason: 'libritts_r alone carries hundreds of narrators');
    });

    test('the audiobook-trained one is on offer and can be pronounced', () {
      final v = catalogue.byKey('en_US-libritts_r-medium');
      expect(v, isNotNull,
          reason: 'the best shot at a narrator voice on this device');
      expect(v!.speakers, greaterThan(500));
      expect(canPronounce(v.languageCode), isTrue);
    });

    test('single-speaker voices report exactly one', () {
      final alan = catalogue.byKey('en_GB-alan-medium');
      expect(alan, isNotNull);
      expect(alan!.speakers, 1);
    });
  });
}
