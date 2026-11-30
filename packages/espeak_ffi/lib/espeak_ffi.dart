/// espeak-ng, as much of it as turning text into phonemes needs.
///
/// This package is deliberately separable. espeak-ng is GPLv3 with no
/// linking exception, which is fine for a build that never leaves your own
/// device and is a real problem for an app store. Keeping it here — rather
/// than inside lib/ — means it can be dropped for a differently-licensed
/// phonemizer by removing one dependency, without touching the reader.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

const String _libName = 'espeak_ffi';

DynamicLibrary _open() {
  if (Platform.isAndroid) return DynamicLibrary.open('lib$_libName.so');
  if (Platform.isIOS || Platform.isMacOS) {
    // statically linked into the app binary on Apple platforms
    return DynamicLibrary.process();
  }
  if (Platform.isWindows) return DynamicLibrary.open('$_libName.dll');
  return DynamicLibrary.open('lib$_libName.so');
}

typedef _InitC = Int32 Function(Pointer<Utf8>);
typedef _InitDart = int Function(Pointer<Utf8>);
typedef _VoiceC = Int32 Function(Pointer<Utf8>);
typedef _VoiceDart = int Function(Pointer<Utf8>);
typedef _PhonemizeC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32);
typedef _PhonemizeDart = int Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _AvailC = Int32 Function();
typedef _AvailDart = int Function();

/// Thrown when espeak cannot be started or cannot speak the voice asked for.
class EspeakException implements Exception {
  const EspeakException(this.message);
  final String message;
  @override
  String toString() => 'EspeakException: $message';
}

/// The library, opened once.
class Espeak {
  Espeak._(this._lib) {
    _init = _lib.lookupFunction<_InitC, _InitDart>('grimmic_espeak_init');
    _setVoice =
        _lib.lookupFunction<_VoiceC, _VoiceDart>('grimmic_espeak_set_voice');
    _phonemize = _lib.lookupFunction<_PhonemizeC, _PhonemizeDart>(
        'grimmic_espeak_phonemize');
    _available =
        _lib.lookupFunction<_AvailC, _AvailDart>('grimmic_espeak_available');
  }

  static Espeak? _instance;

  /// Open the library. Cheap after the first call.
  static Espeak open() => _instance ??= Espeak._(_open());

  final DynamicLibrary _lib;
  late final _InitDart _init;
  late final _VoiceDart _setVoice;
  late final _PhonemizeDart _phonemize;
  late final _AvailDart _available;

  bool _started = false;

  /// Was the library built with espeak in it at all?
  bool get isAvailable => _available() == 1;

  /// Sample rate espeak reports, or a throw explaining why it would not
  /// start. [dataDir] is the directory CONTAINING `espeak-ng-data`.
  int start(String dataDir) {
    if (_started) return 0;
    final ptr = dataDir.toNativeUtf8();
    try {
      final rate = _init(ptr);
      if (rate < 0) {
        throw EspeakException(
            'espeak would not start with data at $dataDir (code $rate)');
      }
      _started = true;
      return rate;
    } finally {
      calloc.free(ptr);
    }
  }

  /// Choose a voice.
  ///
  /// Use espeak's own naming — "gmw/en" for British English. The obvious
  /// "en-gb" is NOT a voice name here: it returns not-found and leaves the
  /// previous voice in place, so the text comes out in the wrong accent
  /// with no error to explain it.
  void setVoice(String name) {
    final ptr = name.toNativeUtf8();
    try {
      final code = _setVoice(ptr);
      if (code != 0) {
        throw EspeakException('no espeak voice called "$name" (code $code)');
      }
    } finally {
      calloc.free(ptr);
    }
  }

  /// IPA phonemes for [text], with stress marks.
  String phonemize(String text) {
    if (text.isEmpty) return '';
    // Phonemes run longer than their text; four times plus a floor is
    // comfortable for any sentence a book contains.
    final size = text.length * 6 + 256;
    final input = text.toNativeUtf8();
    final out = calloc<Uint8>(size).cast<Utf8>();
    try {
      final written = _phonemize(input, out, size);
      if (written < 0) {
        throw const EspeakException('espeak could not phonemize that');
      }
      return out.toDartString();
    } finally {
      calloc.free(input);
      calloc.free(out);
    }
  }
}
