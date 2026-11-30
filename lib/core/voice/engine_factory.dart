/// Building the reader's chosen voice, or saying honestly that it cannot.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../kokoro/audio_sink.dart';
import '../kokoro/espeak_phonemizer.dart';
import '../kokoro/kokoro_tts.dart';
import '../kokoro/model_store.dart';
import '../kokoro/ort_session.dart';
import '../kokoro/tokenizer.dart';
import '../kokoro/voice_bank.dart';
import '../narrator.dart';
import 'catalogue.dart';
import 'piper_tts.dart';
import 'voice_store.dart';

/// The published list of voices: the bundled copy, which is enough to
/// choose from with no connection.
Future<VoiceCatalogue> loadVoiceCatalogue() async =>
    VoiceCatalogue.fromJson(
        await rootBundle.loadString('assets/tts/piper-voices.json'));

/// A ready-to-use engine for [voiceKey], or null when it is not installed
/// or this platform has no espeak in it.
///
/// Null rather than a throw: a voice that will not load must leave the
/// reader on the system one, not leave them with a book that stays silent.
Future<TtsEngine?> buildPiperEngine(Directory root, String voiceKey,
    {int speaker = 0}) async {
  if (voiceKey.isEmpty) return null;
  try {
    if (isKokoro(voiceKey)) return _buildKokoro(root);
    final catalogue = await loadVoiceCatalogue();
    final voice = catalogue.byKey(voiceKey);
    if (voice == null) return null;

    final store = VoiceStore(root);
    if (!store.isInstalled(voice)) return null;

    final engine = PiperTts(
      voice: voice,
      store: store,
      phonemizer: EspeakPhonemizer(root),
      sink: FileAudioSink(voiceScratchDir(root)),
      speaker: speaker,
    );
    await engine.init();
    return engine;
  } catch (e) {
    debugPrint('voice "$voiceKey" would not load: $e');
    return null;
  }
}

/// The Kokoro voice: a different model, a different tokenizer and its own
/// 510 KB style bank, but the same espeak phonemes and the same audio path.
Future<TtsEngine?> _buildKokoro(Directory root) async {
  final store = ModelStore(kokoroModelDir(root));
  if (await store.state() != ModelState.ready) return null;

  final vocab = PhonemeVocab.fromJson(
      await rootBundle.loadString('assets/tts/vocab.json'));
  final bank = VoiceBank.fromBytes(
      (await rootBundle.load('assets/tts/bm_lewis.bin')).buffer.asUint8List());

  final engine = KokoroTts(
    phonemizer: EspeakPhonemizer(root),
    session: OrtKokoroSession(store.file.path),
    vocab: vocab,
    voice: bank,
    sink: FileAudioSink(voiceScratchDir(root)),
  )..cacheDir = renderCacheDir(root);
  await engine.init();
  return engine;
}

/// Where the Kokoro model lives. Kept beside the voices, so "how much have
/// I got on this device" has one answer.
Directory kokoroModelDir(Directory root) =>
    Directory('${root.path}${Platform.pathSeparator}voices');

/// Where sentences rendered in advance are kept. Separate from the voices,
/// because this is a cache and they are not.
Directory renderCacheDir(Directory root) =>
    Directory('${root.path}${Platform.pathSeparator}rendered');

/// What a change in the voice screen asks of a reading already under way.
enum VoiceSwitch {
  /// The same model read by a different narrator: an argument to each run.
  narrator,

  /// A different model: seventy-five megabytes off the disk.
  reload,

  /// Nothing to do.
  none,
}

/// Decide what to do when the reader comes back from the voice screen.
///
/// This is its own function because getting it wrong is silent. The reader
/// used to re-apply only the voice KEY on the way back; picking a
/// different narrator of the same voice left the key unchanged, so nothing
/// happened at all and the book carried on in the first narrator no matter
/// which of the nine hundred was chosen.
///
/// [liveKey] is the voice the running engine was built for, or null when
/// there is no Piper engine running.
VoiceSwitch voiceSwitchFor({
  required String wantKey,
  required int wantSpeaker,
  required String? liveKey,
  required int liveSpeaker,
  required bool liveIsKokoro,
}) {
  if (wantKey.isEmpty) return VoiceSwitch.none;
  if (liveIsKokoro) {
    // Kokoro carries exactly one voice, so there is no narrator to change
    return isKokoro(wantKey) ? VoiceSwitch.none : VoiceSwitch.reload;
  }
  if (liveKey == null || liveKey != wantKey) return VoiceSwitch.reload;
  return wantSpeaker == liveSpeaker ? VoiceSwitch.none : VoiceSwitch.narrator;
}
