/// The voice: 510 style vectors of 256 floats, one per possible token count.
///
/// The desktop carries all 54 Kokoro voices in a 28 MB numpy archive. The
/// phone ships exactly one — bm_lewis — as a flat little-endian float32
/// block, which is 510 KB. `scratchpad/extract_voice.py` in the desktop repo
/// produced it and proved the extraction byte-identical.
library;

import 'dart:typed_data';

const int styleRows = 510;
const int styleDim = 256;

class VoiceBank {
  VoiceBank(this._values)
      : assert(_values.length == styleRows * styleDim,
            'a voice is $styleRows x $styleDim floats');

  final Float32List _values;

  /// Read the flat file exactly as numpy wrote it: little-endian float32,
  /// C order. Endianness is explicit because a phone is not guaranteed to
  /// agree with the machine that wrote the file.
  factory VoiceBank.fromBytes(Uint8List bytes) {
    final need = styleRows * styleDim * 4;
    if (bytes.length != need) {
      throw ArgumentError(
          'voice file is ${bytes.length} bytes, expected $need');
    }
    final view = ByteData.sublistView(bytes);
    final out = Float32List(styleRows * styleDim);
    for (var i = 0; i < out.length; i++) {
      out[i] = view.getFloat32(i * 4, Endian.little);
    }
    return VoiceBank(out);
  }

  /// The style vector for a phrase of [tokenCount] tokens. Kokoro indexes the
  /// bank by token count — a longer phrase is spoken with a different style
  /// row, which is why the same words can sound slightly different in a
  /// different sentence.
  Float32List styleFor(int tokenCount) {
    final row = tokenCount.clamp(0, styleRows - 1);
    return Float32List.sublistView(_values, row * styleDim, (row + 1) * styleDim);
  }
}
