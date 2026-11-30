/// The voice list, read from Piper's own published index, and the store
/// that puts voices on the device.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/voice/catalogue.dart';
import 'package:grimmic/core/voice/voice_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

late VoiceCatalogue catalogue;

void main() {
  setUpAll(() {
    catalogue = VoiceCatalogue.fromJson(
        File('assets/tts/piper-voices.json').readAsStringSync());
  });

  group('the published index', () {
    test('reads every voice', () {
      expect(catalogue.voices.length, greaterThan(100));
    });

    test('each voice knows where its files are and how big they are', () {
      for (final v in catalogue.voices) {
        expect(v.key, isNotEmpty);
        expect(v.modelUrl, startsWith('https://'));
        expect(v.modelUrl, endsWith('.onnx'));
        expect(v.configUrl, endsWith('.onnx.json'));
        expect(v.modelBytes, greaterThan(1000000),
            reason: '${v.key} claims to be ${v.modelBytes} bytes');
      }
    });

    test('English is offered first', () {
      expect(catalogue.voices.first.isEnglish, isTrue);
      // and the whole English block comes before anything else
      final firstOther =
          catalogue.voices.indexWhere((v) => !v.isEnglish);
      final lastEnglish =
          catalogue.voices.lastIndexWhere((v) => v.isEnglish);
      expect(lastEnglish, lessThan(firstOther));
    });

    test('the default voice is really in the list', () {
      final v = catalogue.byKey(VoiceCatalogue.defaultVoiceKey);
      expect(v, isNotNull, reason: 'the fallback voice does not exist');
      expect(v!.isEnglish, isTrue);
      expect(v.languageLabel, contains('English'));
    });

    test('there are British voices to choose between', () {
      final british = catalogue.voices
          .where((v) => v.languageCode == 'en_GB')
          .toList();
      expect(british.length, greaterThan(3),
          reason: 'only ${british.length} British voices');
      expect(british.map((v) => v.name), contains('alan'));
    });

    test('languages are listed without repeats', () {
      final langs = catalogue.languages;
      expect(langs.length, greaterThan(20));
      expect(langs.toSet().length, langs.length);
      expect(langs.first, contains('English'));
    });

    test('a voice describes itself readably', () {
      final v = catalogue.byKey(VoiceCatalogue.defaultVoiceKey)!;
      expect(v.summary, contains('alan'));
      expect(v.summary, contains('MB'));
      expect(v.languageLabel, 'English (Great Britain)');
    });

    test('one broken entry does not empty the list', () {
      final broken = jsonEncode({
        'good': {
          'key': 'good',
          'name': 'Good',
          'language': {'code': 'en_GB', 'name_english': 'English'},
          'quality': 'medium',
          'files': {
            'a/good.onnx': {'size_bytes': 2000000, 'md5_digest': 'x'},
            'a/good.onnx.json': {'size_bytes': 100},
          },
        },
        'bad': {'key': 'bad', 'language': 'not a map'},
        'noFiles': {'key': 'noFiles', 'files': {}},
      });
      final c = VoiceCatalogue.fromJson(broken);
      expect(c.voices.map((v) => v.key), ['good']);
    });

    test('rubbish gives an empty list rather than throwing', () {
      expect(VoiceCatalogue.fromJson('[]').voices, isEmpty);
      expect(VoiceCatalogue.fromJson('null').voices, isEmpty);
    });
  });

  group('installing a voice', () {
    late Directory root;
    late VoiceInfo voice;
    late VoiceInfo other;

    /// Stand-ins, so the tests are not shuffling 60 MB about to prove
    /// something about resuming.
    VoiceInfo fake(String key, int bytes) => VoiceInfo(
          key: key,
          name: key,
          languageCode: 'en_GB',
          languageName: 'English',
          country: 'Great Britain',
          quality: 'medium',
          modelPath: 'x/$key.onnx',
          configPath: 'x/$key.onnx.json',
          modelBytes: bytes,
          modelMd5: '',
          speakers: 1,
        );

    setUp(() {
      root = Directory.systemTemp.createTempSync('grimmic_voices');
      voice = fake('alan', 50000);
      other = fake('northern', 32000);
    });
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    /// Serves a body of exactly the size the index claims FOR THE VOICE
    /// ASKED FOR — serving one fixed size is how this harness first lied.
    http.Client server({int? cutAfter, bool ignoreRange = false}) =>
        MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('.json')) {
            return http.StreamedResponse(
                Stream.value(utf8.encode('{"audio":{"sample_rate":22050}}')),
                200);
          }
          final wanted = request.url.path.contains(other.key) ? other : voice;
          var from = 0;
          final range = request.headers['Range'];
          if (range != null && !ignoreRange) {
            from = int.parse(
                RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          }
          var length = wanted.modelBytes - from;
          if (cutAfter != null && length > cutAfter) length = cutAfter;
          return http.StreamedResponse(
            Stream.value(List<int>.filled(length, 7)),
            range != null && !ignoreRange ? 206 : 200,
          );
        });

    test('a fresh store has nothing installed', () {
      final s = VoiceStore(root, client: server());
      expect(s.isInstalled(voice), isFalse);
      expect(s.installedKeys(), isEmpty);
      expect(s.bytesOnDisk, 0);
    });

    test('installing puts both files where they belong', () async {
      final s = VoiceStore(root, client: server());
      await s.install(voice);
      expect(s.isInstalled(voice), isTrue);
      expect(s.modelFile(voice.key).lengthSync(), voice.modelBytes);
      expect(s.configFile(voice.key).existsSync(), isTrue);
      expect(s.installedKeys(), [voice.key]);
    });

    test('progress is reported on the way', () async {
      final seen = <double>[];
      await VoiceStore(root, client: server())
          .install(voice, onProgress: (p) => seen.add(p.fraction));
      expect(seen, isNotEmpty);
      expect(seen.last, closeTo(1.0, 0.001));
    });

    test('a truncated download is not counted as installed', () async {
      final s = VoiceStore(root, client: server(cutAfter: 5000));
      await expectLater(
          s.install(voice), throwsA(isA<VoiceDownloadException>()));
      expect(s.isInstalled(voice), isFalse);
      // but what arrived is kept, so the next attempt resumes
      expect(File('${s.modelFile(voice.key).path}.part').lengthSync(), 5000);
    });

    test('a resumed download asks only for the rest', () async {
      String? asked;
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('.json')) {
          return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
        }
        asked = request.headers['Range'];
        final from = int.parse(
            RegExp(r'bytes=(\d+)-').firstMatch(asked!)!.group(1)!);
        return http.StreamedResponse(
            Stream.value(List<int>.filled(voice.modelBytes - from, 7)), 206);
      });
      final s = VoiceStore(root, client: client);
      s.dir.createSync(recursive: true);
      File('${s.modelFile(voice.key).path}.part')
          .writeAsBytesSync(List<int>.filled(1000, 7));
      await s.install(voice);
      expect(asked, 'bytes=1000-');
      expect(s.isInstalled(voice), isTrue);
    });

    test('a server that ignores Range does not corrupt the file', () async {
      final s = VoiceStore(root, client: server(ignoreRange: true));
      s.dir.createSync(recursive: true);
      File('${s.modelFile(voice.key).path}.part')
          .writeAsBytesSync(List<int>.filled(1000, 7));
      await s.install(voice);
      expect(s.modelFile(voice.key).lengthSync(), voice.modelBytes,
          reason: 'the restart was appended to the old partial');
    });

    test('installing twice does not download twice', () async {
      var requests = 0;
      final client = MockClient.streaming((request, _) async {
        requests++;
        if (request.url.path.endsWith('.json')) {
          return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
        }
        return http.StreamedResponse(
            Stream.value(List<int>.filled(voice.modelBytes, 7)), 200);
      });
      final s = VoiceStore(root, client: client);
      await s.install(voice);
      final after = requests;
      await s.install(voice);
      expect(requests, after, reason: 'it fetched the voice again');
    });

    test('removing a voice takes both files with it', () async {
      final s = VoiceStore(root, client: server());
      await s.install(voice);
      s.remove(voice.key);
      expect(s.isInstalled(voice), isFalse);
      expect(s.modelFile(voice.key).existsSync(), isFalse);
      expect(s.configFile(voice.key).existsSync(), isFalse);
      expect(s.installedKeys(), isEmpty);
    });

    test('several voices can live side by side', () async {
      final s = VoiceStore(root, client: server());
      await s.install(voice);
      await s.install(other);
      expect(s.installedKeys().length, 2);
      expect(s.isInstalled(voice), isTrue);
      expect(s.isInstalled(other), isTrue);
      expect(s.modelFile(other.key).lengthSync(), other.modelBytes,
          reason: 'the second voice got the first voice\'s size');
      expect(s.bytesOnDisk, greaterThan(voice.modelBytes));
    });
  });
}
