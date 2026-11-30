/// Choosing a voice without wading through a hundred and seventy of them.
///
/// Three things the reader asked for: one voice already on the device so
/// nothing has to be downloaded to read at all, the voices you HAVE listed
/// before the ones you would have to fetch, and a handful of narrators
/// instead of nine hundred.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/settings.dart';
import 'package:grimmic/core/voice/catalogue.dart';
import 'package:grimmic/core/voice/engine_factory.dart';
import 'package:grimmic/core/voice/narrators.dart';
import 'package:grimmic/core/voice/voice_store.dart';
import 'package:grimmic/ui/voice_screen.dart';

late Directory _root;
late VoiceStore _store;
late Settings _settings;

/// Two voices is enough to prove an order.
final _catalogue = VoiceCatalogue([
  const VoiceInfo(
    key: 'en_US-libritts_r-medium',
    name: 'libritts_r',
    languageCode: 'en_US',
    languageName: 'English',
    country: 'United States',
    quality: 'medium',
    modelPath: 'a.onnx',
    configPath: 'a.onnx.json',
    modelBytes: 8,
    modelMd5: '',
    speakers: 904,
  ),
  const VoiceInfo(
    key: 'en_GB-alan-medium',
    name: 'alan',
    languageCode: 'en_GB',
    languageName: 'English',
    country: 'Great Britain',
    quality: 'medium',
    modelPath: 'b.onnx',
    configPath: 'b.onnx.json',
    modelBytes: 8,
    modelMd5: '',
    speakers: 1,
  ),
]);

void _install(String key, {int bytes = 8}) {
  final d = _store.dir;
  if (!d.existsSync()) d.createSync(recursive: true);
  _store.modelFile(key).writeAsBytesSync(List.filled(bytes, 0));
  _store.configFile(key).writeAsStringSync('{}');
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(
    home: VoiceScreen(
        settings: _settings, catalogue: _catalogue, store: _store),
  ));
  await tester.pump();
}

void main() {
  setUp(() async {
    _root = Directory.systemTemp.createTempSync('grimmic_voice');
    _store = VoiceStore(_root);
    _settings = await Settings.load(_root);
    _settings.theme = 'ink';
    _settings.voice = 'en_US-libritts_r-medium';
    _settings.voiceSpeaker = 769;
  });
  tearDown(() {
    _store.close();
    try {
      _root.deleteSync(recursive: true);
    } catch (_) {}
  });

  // ------------------------------------------------ the voice that ships

  test('the app carries one voice, and it is the one in use', () {
    expect(VoiceStore.bundledKey, 'en_US-libritts_r-medium');
  });

  test('the bundled voice is unpacked onto the device', () async {
    expect(_store.modelFile(VoiceStore.bundledKey).existsSync(), isFalse);

    final asked = <String>[];
    final done = await _store.unpackBundled(load: (path) async {
      asked.add(path);
      return Uint8List.fromList(List.filled(8, 7));
    });

    expect(done, isTrue);
    expect(asked, [
      'assets/tts/voices/en_US-libritts_r-medium.onnx.json',
      'assets/tts/voices/en_US-libritts_r-medium.onnx',
    ]);
    expect(_store.modelFile(VoiceStore.bundledKey).lengthSync(), 8);
    expect(_store.configFile(VoiceStore.bundledKey).existsSync(), isTrue);
  });

  test('and is not unpacked a second time', () async {
    await _store.unpackBundled(
        load: (_) async => Uint8List.fromList(List.filled(8, 7)));
    var calls = 0;
    final done = await _store.unpackBundled(load: (_) async {
      calls++;
      return Uint8List.fromList(List.filled(8, 7));
    });
    expect(done, isFalse);
    expect(calls, 0, reason: '79 MB should be copied once, not every launch');
  });

  test('a failed unpack leaves no half-voice behind', () async {
    final done = await _store.unpackBundled(load: (path) async {
      if (path.endsWith('.onnx')) throw const FileSystemException('no room');
      return Uint8List.fromList(List.filled(8, 7));
    });
    expect(done, isFalse);
    expect(_store.modelFile(VoiceStore.bundledKey).existsSync(), isFalse,
        reason: 'a truncated model fails inside the runtime with nothing '
            'to say about why — better to have none');
    expect(_store.configFile(VoiceStore.bundledKey).existsSync(), isFalse);
  });

  // ------------------------------------------------------- the ordering

  testWidgets('voices on the device are listed before the downloads',
      (tester) async {
    _install('en_US-libritts_r-medium');
    await _open(tester);

    expect(find.text('On this device'), findsOneWidget);
    expect(find.text('More voices to download'), findsOneWidget);

    final here = tester.getTopLeft(find.text('On this device')).dy;
    final rest = tester.getTopLeft(find.text('More voices to download')).dy;
    expect(here, lessThan(rest));

    // and the installed voice sits above the ones you would have to
    // fetch. Its name appears twice — once in the Reading in card at the
    // top, once in the list — and it is the list entry that matters.
    final mine = tester.getTopLeft(find.text('libritts_r').last).dy;
    expect(mine, greaterThan(here));
    expect(mine, lessThan(rest));
  });

  testWidgets('with nothing installed there is no empty section',
      (tester) async {
    await _open(tester);
    expect(find.text('On this device'), findsNothing);
    expect(find.text('More voices to download'), findsNothing);
    expect(find.text('Voices'), findsOneWidget);
  });

  _freshInstallTests();
  _pinTests();
  _previewTests();

  // ------------------------------------------- coming back from it
  _switchTests();

  // ------------------------------------------------------ the narrators

  test('six narrators are offered, and one of them is the one in use', () {
    expect(defaultNarratorPins.length, 6);
    expect(defaultNarratorPins, contains(876),
        reason: 'no. 877 is the one chosen by ear to read with');
    expect(defaultNarratorPins.toSet().length, 6, reason: 'no duplicates');
    for (final n in defaultNarratorPins) {
      expect(n, inInclusiveRange(0, 903));
    }
  });

  testWidgets('the picker shows six, not nine hundred', (tester) async {
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    expect(find.byType(Slider), findsNothing,
        reason: 'the 904-wide slider is what "too many options" meant');
    expect(find.textContaining('no. 770'), findsWidgets);
    expect(find.text('All 904…'), findsOneWidget);
  });

  testWidgets('all nine hundred are still reachable for anyone who wants',
      (tester) async {
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('All 904…'));
    await tester.pumpAndSettle();

    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('Just the six'), findsOneWidget);
  });

  testWidgets('picking one of the six sticks', (tester) async {
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('no. ${defaultNarratorPins.first + 1}'));
    await tester.pumpAndSettle();

    expect(_settings.voiceSpeaker, defaultNarratorPins.first);
    final saved = await Settings.load(_root);
    expect(saved.voiceSpeaker, defaultNarratorPins.first);
  });

  testWidgets('a narrator chosen from the full list is not hidden afterwards',
      (tester) async {
    // Picking no. 500 and then collapsing back to the six must not leave
    // the selection invisible in its own picker.
    _settings.voiceSpeaker = 499;
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    expect(find.textContaining('no. 500'), findsWidgets);
  });
}


/// Coming back from the voice screen with a different narrator.
///
/// This is the defect the reader reported: the presets changed the
/// setting, the chips moved, and the book carried on in the first
/// narrator — because only the voice KEY was re-applied on the way back
/// and the key had not changed.
void _switchTests() {
  const libritts = 'en_US-libritts_r-medium';

  test('a different narrator of the same voice changes the narrator', () {
    expect(
        voiceSwitchFor(
          wantKey: libritts,
          wantSpeaker: 108,
          liveKey: libritts,
          liveSpeaker: 769,
          liveIsKokoro: false,
        ),
        VoiceSwitch.narrator,
        reason: 'this is the one that silently did nothing');
  });

  test('and does NOT reload seventy-five megabytes to do it', () {
    expect(
        voiceSwitchFor(
            wantKey: libritts,
            wantSpeaker: 108,
            liveKey: libritts,
            liveSpeaker: 769,
            liveIsKokoro: false),
        isNot(VoiceSwitch.reload));
  });

  test('a different voice reloads', () {
    expect(
        voiceSwitchFor(
            wantKey: 'en_GB-alan-medium',
            wantSpeaker: 0,
            liveKey: libritts,
            liveSpeaker: 769,
            liveIsKokoro: false),
        VoiceSwitch.reload);
  });

  test('the same narrator of the same voice does nothing', () {
    expect(
        voiceSwitchFor(
            wantKey: libritts,
            wantSpeaker: 769,
            liveKey: libritts,
            liveSpeaker: 769,
            liveIsKokoro: false),
        VoiceSwitch.none);
  });

  test('with no engine running yet, the voice is loaded', () {
    expect(
        voiceSwitchFor(
            wantKey: libritts,
            wantSpeaker: 769,
            liveKey: null,
            liveSpeaker: -1,
            liveIsKokoro: false),
        VoiceSwitch.reload);
  });

  test('Kokoro has one voice, so a narrator change is not a thing', () {
    expect(
        voiceSwitchFor(
            wantKey: kokoroVoiceKey,
            wantSpeaker: 400,
            liveKey: null,
            liveSpeaker: -1,
            liveIsKokoro: true),
        VoiceSwitch.none);
  });

  test('but leaving Kokoro for a Piper voice reloads', () {
    expect(
        voiceSwitchFor(
            wantKey: libritts,
            wantSpeaker: 0,
            liveKey: null,
            liveSpeaker: -1,
            liveIsKokoro: true),
        VoiceSwitch.reload);
  });

  test('no voice chosen at all leaves the system voice alone', () {
    expect(
        voiceSwitchFor(
            wantKey: '',
            wantSpeaker: 0,
            liveKey: null,
            liveSpeaker: -1,
            liveIsKokoro: false),
        VoiceSwitch.none);
  });
}

/// The six are a starting point, not a verdict.
///
/// The app cannot hear, so it cannot know which of nine hundred narrators
/// is worth keeping. The reader pins the ones they like; the defaults are
/// only what the picker opens with.
void _pinTests() {
  testWidgets('a narrator can be pinned to the front of the picker',
      (tester) async {
    _settings.voiceSpeaker = 812;      // one the defaults never offered
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    expect(find.text('Pin this one'), findsOneWidget);
    await tester.tap(find.text('Pin this one'));
    await tester.pumpAndSettle();

    expect(_settings.narratorPins, contains(812));
    expect(find.text('Pinned'), findsOneWidget);

    final saved = await Settings.load(_root);
    expect(saved.narratorPins, contains(812),
        reason: 'a pin that does not survive the app closing is not a pin');
  });

  testWidgets('and unpinned again', (tester) async {
    _settings.voiceSpeaker = defaultNarratorPins.first;
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pinned'));
    await tester.pumpAndSettle();

    expect(_settings.narratorPins, isNot(contains(defaultNarratorPins.first)));
  });

  testWidgets('a remembered number can be typed instead of scrubbed for',
      (tester) async {
    // Nine hundred is not a slider you can land on a number with.
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All 904…'));
    await tester.pumpAndSettle();

    // the go-to box sits in the Reading in card, above the search field
    await tester.enterText(find.byType(TextField).first, '812');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();

    expect(_settings.voiceSpeaker, 811, reason: 'no. 812 is index 811');
    expect(find.textContaining('no. 812'), findsWidgets);
  });

  testWidgets('a number outside the voice is pulled into range',
      (tester) async {
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All 904…'));
    await tester.pumpAndSettle();

    // the go-to box sits in the Reading in card, above the search field
    await tester.enterText(find.byType(TextField).first, '99999');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();

    expect(_settings.voiceSpeaker, 903);
  });

  testWidgets('the pinned ones are what the picker offers', (tester) async {
    _settings.narratorPins = [3, 812];
    _settings.voiceSpeaker = 3;
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    expect(find.textContaining('no. 4'), findsWidgets);
    expect(find.textContaining('no. 813'), findsWidgets);
    expect(find.textContaining('no. 770'), findsNothing,
        reason: 'a default that was replaced should be gone');
  });
}

/// Hearing a narrator, when the first one costs seventy-five megabytes.
void _previewTests() {
  testWidgets('the first press says it is loading, not just "Reading"',
      (tester) async {
    // Thirteen seconds of silence with the button saying "Reading…" is
    // indistinguishable from a narrator that does not work — which is
    // exactly how it was reported.
    _install('en_US-libritts_r-medium');
    await _open(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hear this one'));
    await tester.pump();

    expect(find.text('Loading…'), findsOneWidget);
    expect(find.text('Hear this one'), findsNothing);
  });
}

/// A fresh install must READ in the voice it ships with.
///
/// Unpacking 79 MB of narrator is not the same as choosing it. The reader
/// gives up on an empty voice key and stays on the system voice, so the
/// app shipped a voice and then read aloud in the phone's own until
/// somebody went and picked it by hand. Found on the iPhone, where there
/// was no months-old setting to hide it.
void _freshInstallTests() {
  test('an empty voice setting means the system voice', () async {
    final s = await Settings.load(_root);
    expect(s.voice, isEmpty, reason: 'this is what a fresh install looks like');
  });

  test('choosing the bundled voice sticks', () async {
    final s = await Settings.load(_root);
    s.update((x) => x.voice = VoiceStore.bundledKey);
    await s.flush();

    final again = await Settings.load(_root);
    expect(again.voice, VoiceStore.bundledKey);
    expect(again.voice, isNotEmpty,
        reason: 'an empty key is what sent it to the system voice');
  });

  test('an already-chosen voice is never overwritten', () async {
    // The fix must not stamp on a reader who picked something else.
    final s = await Settings.load(_root);
    s.update((x) => x.voice = 'en_GB-alan-medium');
    await s.flush();

    final again = await Settings.load(_root);
    expect(again.voice, 'en_GB-alan-medium');
    expect(again.voice.isEmpty, isFalse);
  });
}
