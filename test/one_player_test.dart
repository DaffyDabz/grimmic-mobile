/// The whole app gets ONE audio player.
///
/// just_audio_background allows exactly one AudioPlayer in the process and
/// throws "supports only a single player instance" on the second. Every
/// engine used to build its own sink, and every sink its own player — so
/// auditioning a narrator in the voice picker left a player alive, and the
/// next book would not read aloud at all. The reading was dead for the
/// rest of the session, with nothing on screen to say why.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/audio_sink.dart';

void main() {
  // AudioPlayer reaches for platform channels the moment it is built.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('grimmic_sink'));
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('two sinks share one player', () {
    // The voice picker's audition engine and the reader's engine are two
    // different engines, alive at the same time.
    final audition = FileAudioSink(Directory('${root.path}/a'));
    final reading = FileAudioSink(Directory('${root.path}/b'));

    expect(identical(audition.debugPlayer, reading.debugPlayer), isTrue,
        reason: 'a second player is what the plugin refuses');

    audition.dispose();
  });

  test('and letting one go does not take the player with it', () async {
    // Closing the voice picker must not silence every book afterwards.
    final audition = FileAudioSink(Directory('${root.path}/a'));
    final player = audition.debugPlayer;
    await audition.dispose();

    final reading = FileAudioSink(Directory('${root.path}/b'));
    expect(identical(reading.debugPlayer, player), isTrue);
  });
}
