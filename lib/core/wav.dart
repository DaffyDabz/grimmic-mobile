/// Kokoro hands back raw float32 samples; every audio player wants a file.
/// This wraps the samples in a WAV container, and reads one back.
library;

import 'dart:typed_data';

const int _headerBytes = 44;

/// 16-bit mono PCM WAV bytes for [samples] at [sampleRate].
Uint8List encodeWav(Float32List samples, int sampleRate) {
  final dataBytes = samples.length * 2;
  final out = Uint8List(_headerBytes + dataBytes);
  final view = ByteData.sublistView(out);

  void ascii(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      out[at + i] = s.codeUnitAt(i);
    }
  }

  ascii(0, 'RIFF');
  view.setUint32(4, 36 + dataBytes, Endian.little); // size after this field
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  view.setUint32(16, 16, Endian.little); // PCM chunk size
  view.setUint16(20, 1, Endian.little); // format: PCM
  view.setUint16(22, 1, Endian.little); // channels: mono
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, sampleRate * 2, Endian.little); // byte rate
  view.setUint16(32, 2, Endian.little); // block align
  view.setUint16(34, 16, Endian.little); // bits per sample
  ascii(36, 'data');
  view.setUint32(40, dataBytes, Endian.little);

  for (var i = 0; i < samples.length; i++) {
    // Scale by 32768 and clamp, matching the decoder's divisor, so a round
    // trip loses only the quantisation step. Clamping is what stops a hot
    // sample wrapping to the opposite sign — an audible click.
    final v = samples[i].clamp(-1.0, 1.0);
    view.setInt16(_headerBytes + i * 2,
        (v * 32768).round().clamp(-32768, 32767), Endian.little);
  }
  return out;
}

class WavData {
  const WavData(this.samples, this.sampleRate, this.channels);
  final Float32List samples;
  final int sampleRate;
  final int channels;

  double get seconds => samples.length / (sampleRate * channels);
}

/// Read a 16-bit PCM WAV. Enough of the format for our own files and for the
/// fixtures the desktop writes — it walks the chunks rather than assuming a
/// 44-byte header, because real writers insert extra chunks.
WavData decodeWav(Uint8List bytes) {
  if (bytes.length < 12) throw ArgumentError('not a WAV: too short');
  final view = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw ArgumentError('not a WAV: bad RIFF/WAVE tags');
  }

  var at = 12;
  var sampleRate = 0, channels = 1, bits = 16, format = 1;
  while (at + 8 <= bytes.length) {
    final id = tag(at);
    final size = view.getUint32(at + 4, Endian.little);
    final body = at + 8;
    if (id == 'fmt ') {
      format = view.getUint16(body, Endian.little);
      channels = view.getUint16(body + 2, Endian.little);
      sampleRate = view.getUint32(body + 4, Endian.little);
      bits = view.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      if (format != 1 || bits != 16) {
        throw ArgumentError('only 16-bit PCM is supported '
            '(format $format, $bits-bit)');
      }
      final count = size ~/ 2;
      final out = Float32List(count);
      for (var i = 0; i < count; i++) {
        out[i] = view.getInt16(body + i * 2, Endian.little) / 32768.0;
      }
      return WavData(out, sampleRate, channels);
    }
    at = body + size + (size.isOdd ? 1 : 0); // chunks are word-aligned
  }
  throw ArgumentError('WAV has no data chunk');
}
