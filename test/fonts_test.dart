/// Choosing a typeface must actually change the typeface.
///
/// The picker used to list Palatino, Baskerville, Iowan Old Style and
/// Hoefler Text — Apple faces, none of which exist on Android — so most of
/// the chips named something nothing could resolve and the page did not
/// change. These pin that every offered face ships, and that a setting
/// written by the desktop still lands somewhere deliberate.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/ui/theme.dart';
import 'package:yaml/yaml.dart';

void main() {
  late Set<String> declared;
  late Set<String> assetFiles;

  setUpAll(() {
    final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync());
    final fonts = (pubspec['flutter']['fonts'] as YamlList?) ?? YamlList();
    declared = {for (final f in fonts) f['family'] as String};
    assetFiles = {
      for (final f in fonts)
        for (final v in (f['fonts'] as YamlList)) v['asset'] as String,
    };
  });

  test('every face the reader can pick actually ships', () {
    for (final name in readingFonts) {
      if (name == 'System') continue; // deliberately the platform's own
      expect(declared, contains(name),
          reason: 'the picker offers "$name" but nothing bundles it, so '
              'choosing it changes nothing');
    }
  });

  test('every declared font file is really there', () {
    for (final asset in assetFiles) {
      final f = File(asset);
      expect(f.existsSync(), isTrue, reason: '$asset is missing');
      expect(f.lengthSync(), greaterThan(10000),
          reason: '$asset is too small to be a font');
    }
  });

  test('each family has a real italic and a real bold', () {
    for (final family in declared) {
      final own = assetFiles.where((a) =>
          a.toLowerCase().contains(family.toLowerCase().replaceAll(' ', '')));
      expect(own.any((a) => a.contains('Italic')), isTrue,
          reason: '$family has no italic, so emphasis is a smeared slant');
      expect(own.any((a) => a.contains('Bold')), isTrue,
          reason: '$family has no bold, so headings are a smeared thicken');
    }
  });

  test('the app chrome is set in a face that ships', () {
    expect(declared, contains(chromeFont));
  });

  group('a setting this build has never heard of', () {
    test('the desktop\'s faces map to the nearest thing bundled', () {
      for (final legacy in [
        'Georgia', 'Times New Roman', 'Palatino', 'Baskerville',
        'Bookman', 'Cambria', 'Constantia', 'Charter', 'Iowan Old Style',
        'Hoefler Text', 'Garamond',
      ]) {
        final got = resolveReadingFont(legacy);
        expect(got, isNotNull, reason: '$legacy resolved to nothing');
        expect(declared, contains(got),
            reason: '$legacy resolved to "$got", which does not ship');
      }
    });

    test('a sans request gets the platform sans, not a serif', () {
      expect(resolveReadingFont('Helvetica'), isNull);
      expect(resolveReadingFont('Arial'), isNull);
      expect(resolveReadingFont('System'), isNull);
    });

    test('something entirely unknown still reads', () {
      expect(declared, contains(resolveReadingFont('Wingdings')));
      expect(declared, contains(resolveReadingFont('')));
      expect(declared, contains(resolveReadingFont(null)));
    });

    test('a bundled face is passed straight through', () {
      for (final name in readingFonts) {
        if (name == 'System') continue;
        expect(resolveReadingFont(name), name);
      }
    });
  });

  test('every face has a word describing it', () {
    for (final name in readingFonts) {
      expect(readingFontNotes[name], isNotNull);
      expect(readingFontNotes[name], isNotEmpty);
    }
  });
}
