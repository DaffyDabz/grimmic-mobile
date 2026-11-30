/// Playing the audio Kokoro produces.
///
/// just_audio wants a source it can seek, so each sentence is written to a
/// scratch file first. Two files are used in turn: overwriting the file that
/// is still open makes Android's player read a half-written header.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path/path.dart' as p;

import 'kokoro_tts.dart';

/// What the lock screen and the notification shade should say.
///
/// Deliberately global. There is one narration at a time, and the engine
/// that makes the sound has no idea which book it belongs to — the same
/// reason [onRemoteTransport] and the audio-interruption hook in main.dart
/// are shaped this way.
class NowPlaying {
  static String title = 'Grimmic';
  static String author = '';
  static Uri? art;

  /// Roughly where in the book, so the notification is not just a title.
  static String position = '';
}

/// Play or pause arriving from OUTSIDE the app: the notification, the lock
/// screen, a headphone button, a car. The audio has already done as it was
/// told; this is how the reader finds out.
void Function(bool play)? onRemoteTransport;

class FileAudioSink implements AudioSink {
  FileAudioSink(this.scratchDir) {
    // Whoever is listening can pause from the lock screen, and the app has
    // to notice rather than carry on showing a pause button and thinking
    // it is still reading.
    _watch = _player.playingStream.listen((playing) {
      if (playing == _wanted) return;
      _wanted = playing;
      onRemoteTransport?.call(playing);
    });
  }

  /// Somewhere writable and private — the app's cache directory.
  final Directory scratchDir;

  /// ONE player for the whole app.
  ///
  /// just_audio_background allows exactly one AudioPlayer in the process
  /// and throws "supports only a single player instance" on the second.
  /// Every engine used to build its own, so auditioning a narrator in the
  /// voice picker left a player alive and the next book refused to read
  /// aloud at all — the reading was dead until the app was restarted, with
  /// nothing on screen to say why.
  ///
  /// Sharing it also matches what a listener expects: hearing a sample
  /// stops the book, because you cannot listen to two things at once.
  static AudioPlayer? _shared;
  static AudioPlayer get _sharedPlayer => _shared ??= AudioPlayer();

  AudioPlayer get _player => _sharedPlayer;

  /// The shared player, for the test that holds the single-instance rule.
  @visibleForTesting
  AudioPlayer get debugPlayer => _player;
  StreamSubscription<bool>? _watch;
  int _slot = 0;
  bool _stopped = false;

  /// What WE last asked the player to do, so a change we did not ask for
  /// can be told apart from one we did.
  bool _wanted = false;

  int _item = 0;

  @override
  Future<void> play(Uint8List wav) async {
    _stopped = false;
    if (!scratchDir.existsSync()) scratchDir.createSync(recursive: true);
    // alternate files so the one still held open is never overwritten
    _slot ^= 1;
    final file = File(p.join(scratchDir.path, 'say_$_slot.wav'));
    file.writeAsBytesSync(wav, flush: true);

    // A tagged source rather than a bare path: the tag is what the
    // foreground service publishes to the lock screen, and without one
    // just_audio_background refuses the source outright.
    await _player.setAudioSource(AudioSource.file(
      file.path,
      tag: MediaItem(
        id: 'grimmic-${_item++}',
        title: NowPlaying.title,
        artist: NowPlaying.author.isEmpty ? 'Grimmic' : NowPlaying.author,
        album: NowPlaying.position.isEmpty ? null : NowPlaying.position,
        artUri: NowPlaying.art,
      ),
    ));
    if (_stopped) return;

    _wanted = true;
    await _player.play();
    if (_stopped) return;
    // play() also resolves on a PAUSE, and a sentence that was paused has
    // not been read — returning here would advance the book past a line
    // nobody heard.
    if (_player.processingState == ProcessingState.completed) return;
    await _player.processingStateStream.firstWhere(
        (s) => _stopped || s == ProcessingState.completed);
  }

  /// Hold the current sentence where it is, rather than throwing it away.
  ///
  /// With a neural voice a sentence can run to half a minute, and pausing
  /// used to mean hearing the whole line again from the top.
  @override
  Future<bool> hold() async {
    if (_stopped || !_player.playing) return false;
    _wanted = false;
    await _player.pause();
    return true;
  }

  /// Carry on from where [hold] left off.
  @override
  Future<bool> resume() async {
    if (_stopped) return false;
    if (_player.processingState != ProcessingState.ready) return false;
    _wanted = true;
    unawaited(_player.play());
    return true;
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _wanted = false;
    await _player.stop();
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  /// Let this sink go WITHOUT tearing down the shared player.
  ///
  /// Disposing it would take the one player the whole app has with it, so
  /// closing the voice picker would silence every book afterwards. The
  /// player outlives every sink by design; only the listener goes.
  @override
  Future<void> dispose() async {
    await _watch?.cancel();
    _watch = null;
    if (_wanted) {
      _wanted = false;
      try {
        await _player.stop();
      } catch (_) {
        // going away anyway
      }
    }
  }
}
