/// Which accent a voice is actually spoken in.
///
/// Every Piper voice was read with the same British mouth: the accent was
/// worked out per voice and then thrown away, because `phonemize` ignored
/// the `lang` it was handed. An American voice was fed British vowels —
/// "dance", "path", every r — and a French voice would have been read as
/// though it were English.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/espeak_phonemizer.dart';
import 'package:grimmic/core/voice/catalogue.dart';

void main() {
  group('naming an accent espeak will accept', () {
    test('the ways voices spell English all resolve', () {
      for (final name in ['en', 'en-GB', 'en_GB', 'EN-gb', 'en-gb']) {
        expect(espeakVoiceFor(name), 'gmw/en', reason: name);
      }
    });

    test('American is American, not British', () {
      for (final name in ['en-us', 'en_US', 'en-US']) {
        expect(espeakVoiceFor(name), 'gmw/en-US', reason: name);
      }
    });

    test('the other English accents espeak knows are reachable', () {
      expect(espeakVoiceFor('en-gb-scotland'), 'gmw/en-GB-scotland');
      expect(espeakVoiceFor('en-029'), 'gmw/en-029');
      expect(espeakVoiceFor('en-gb-x-rp'), 'gmw/en-GB-x-rp');
    });

    test('an English nobody has heard of falls back to British, not null',
        () {
      expect(espeakVoiceFor('en-AU'), 'gmw/en');
      expect(espeakVoiceFor('en-whatever'), 'gmw/en');
    });

    test('an espeak path is passed straight through', () {
      expect(espeakVoiceFor('gmw/en-US'), 'gmw/en-US');
    });

    test('nothing at all means British, as it always did', () {
      expect(espeakVoiceFor(null), 'gmw/en');
      expect(espeakVoiceFor(''), 'gmw/en');
      expect(espeakVoiceFor('   '), 'gmw/en');
    });

    test('a language this build cannot say returns nothing', () {
      for (final name in ['fr', 'de', 'ru', 'zh-CN', 'ar']) {
        expect(espeakVoiceFor(name), isNull,
            reason: '$name would otherwise be read with an English mouth');
      }
    });
  });

  group('what the picker may offer', () {
    test('English voices are offered', () {
      expect(canPronounce('en_GB'), isTrue);
      expect(canPronounce('en_US'), isTrue);
    });

    test('voices this build cannot pronounce are not', () {
      expect(canPronounce('fr_FR'), isFalse);
      expect(canPronounce('de_DE'), isFalse);
    });

    test('the accent files they need are actually bundled', () {
      // every accent the mapping can return has to be in the data set, or
      // espeak silently keeps whatever voice it had
      for (final code in ['en_GB', 'en_US']) {
        final v = espeakVoiceFor(languageOf(code))!;
        expect(espeakDataFiles, contains('lang/$v'),
            reason: '$v is offered but its tables do not ship');
      }
      for (final v in [
        'gmw/en-GB-scotland',
        'gmw/en-029',
        'gmw/en-GB-x-rp',
        'gmw/en-GB-x-gbclan',
        'gmw/en-GB-x-gbcwmd',
      ]) {
        expect(espeakDataFiles, contains('lang/$v'));
      }
    });
  });
}
