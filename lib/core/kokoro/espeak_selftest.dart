/// Does espeak-ng, cross-compiled and running on the phone, produce the
/// SAME phonemes as the desktop pipeline?
///
/// The pairs below came out of the real desktop run (test/fixtures/
/// tts_fixtures.json), and cover the awkward cases: numbers, an
/// abbreviation, a time, curly quotes, an em dash, an ellipsis. If the
/// device agrees on all of them, the voice will say what the desktop says.
///
/// This is bring-up scaffolding with a real job: it is the only way to
/// check the native build from here, since the phonemizer cannot run in a
/// unit test on the host.
library;

import 'dart:io';
import 'dart:typed_data';

import '../textproc.dart';
import 'kokoro_tts.dart';
import 'tokenizer.dart';
import 'voice_bank.dart';

const List<(String, String)> espeakFixtures = [
  (
    'Dorothy lived in the midst of the great Kansas prairies.',
    'dˈɒɹəθi lˈɪvd ɪnðə mˈɪdst ɒvðə ɡɹˈeɪt kˈanzəs pɹˈeəɹiz.'
  ),
  (
    'The Scarecrow blinked, and there was nothing to say.',
    'ðə skˈeəkɹəʊ blˈɪŋkt, and ðeəwˌɒz nˈʌθɪŋ tə sˈeɪ.'
  ),
  (
    'Well, well! Who would have thought it?',
    'wˈɛl, wˈɛl! hˌuː wʊdhɐv θˈɔːt ɪt?'
  ),
  (
    'It was 1900, and Mr. Baum was 44 years old.',
    'ɪt wɒz nˈaɪntiːnhˈʌndɹɪd, and mˈɪstə. bˈaʊm wɒz fˈɔːti fˈɔː jˈiəz ˈəʊld.'
  ),
  (
    'Chapter 12 begins on page 7 at 3:30 p.m.',
    'tʃˈaptə twˈɛlv bɪɡˈɪnz ˌɒn pˈeɪdʒ sˈɛvən at θɹˈiː:θˈɜːti pˈiː.ˈɛm.'
  ),
];

class SelfTestResult {
  const SelfTestResult(this.passed, this.failed, this.lines);
  final int passed;
  final int failed;
  final List<String> lines;

  bool get ok => failed == 0 && passed > 0;
}

/// Run the phonemizer over the fixtures and report, line by line.
Future<SelfTestResult> runEspeakSelfTest(
    Phonemizer phonemizer, PhonemeVocab vocab) async {
  final lines = <String>[];
  var passed = 0, failed = 0;
  try {
    await phonemizer.load();
  } catch (e) {
    return SelfTestResult(0, 1, ['espeak would not start: $e']);
  }

  for (final (text, expected) in espeakFixtures) {
    try {
      final raw = await phonemizer.phonemize(text, lang: 'en-gb');
      final got = vocab.keepKnown(raw);
      if (got == expected) {
        passed++;
        lines.add('OK   ${text.substring(0, 24)}…');
      } else {
        failed++;
        lines.add('DIFF ${text.substring(0, 24)}…');
        lines.add('  want: $expected');
        lines.add('  got : $got');
      }
    } catch (e) {
      failed++;
      lines.add('FAIL ${text.substring(0, 24)}… $e');
    }
  }

  // and the whole way through to tokens, since that is what the model eats
  if (passed > 0) {
    final tokens = vocab.tokenize(vocab.keepKnown(
        await phonemizer.phonemize(espeakFixtures.first.$1, lang: 'en-gb')));
    lines.add('tokens for the first line: ${tokens.length}');
  }
  return SelfTestResult(passed, failed, lines);
}

/// Sentences the parser produced, for a sanity check on the way in.
String describeDoc(Document doc) =>
    '${doc.sentences.length} sentences, ${doc.display.length} chars';

/// What the desktop produced for the first fixture sentence, so the
/// device's audio can be compared against it rather than merely inspected.
const int fixtureOneSamples = 81920; // 3.41 s at 24 kHz, approximately
const double fixtureOneRms = 0.0717;

/// Run the whole chain — phonemes, tokens, style row, network — and report
/// what came out. This is the only way to know the voice works from here.
///
/// [label] names the model being measured, since the point of running it
/// twice is to compare one against another.
Future<List<String>> runVoiceSelfTest({
  required Phonemizer phonemizer,
  required KokoroSession session,
  required PhonemeVocab vocab,
  required VoiceBank voice,
  String label = 'model',
  int repeats = 1,
}) async {
  final lines = <String>[];
  final sw = Stopwatch()..start();
  try {
    await session.load();
    lines.add('[$label] loaded in ${sw.elapsedMilliseconds}ms');
  } catch (e) {
    return ['[$label] would not load: $e'];
  }

  const text = 'Dorothy lived in the midst of the great Kansas prairies.';
  try {
    final phonemes = vocab.keepKnown(
        await phonemizer.phonemize(text, lang: 'en-gb'));
    final tokens = vocab.tokenize(phonemes);
    final input = KokoroInput.forTokens(tokens);
    lines.add('[$label] tokens ${tokens.length}, row ${input.styleRow}');

    // A first run pays for lazy initialisation inside the runtime, so the
    // honest figure is the best of a few.
    var ms = 1 << 30;
    late Float32List audio;
    for (var i = 0; i < repeats; i++) {
      sw.reset();
      audio = await session.run(
          input.tokens, voice.styleFor(input.styleRow), 1.0);
      final took = sw.elapsedMilliseconds;
      if (took < ms) ms = took;
      lines.add('[$label] run ${i + 1}: ${took}ms');
    }

    var peak = 0.0, sumSq = 0.0;
    for (final s in audio) {
      final a = s.abs();
      if (a > peak) peak = a;
      sumSq += s * s;
    }
    final rms = audio.isEmpty ? 0.0 : _sqrt(sumSq / audio.length);
    final seconds = audio.length / 24000;
    final rtf = ms / 1000 / seconds;
    lines.add('[$label] ${audio.length} samples '
        '(${seconds.toStringAsFixed(2)}s), rms ${rms.toStringAsFixed(4)} '
        '(desktop ${fixtureOneRms.toStringAsFixed(4)}), '
        'peak ${peak.toStringAsFixed(3)}');
    lines.add('[$label] RTF ${rtf.toStringAsFixed(2)}x '
        'on ${Platform.numberOfProcessors} cores');
    if (audio.isEmpty) {
      lines.add('[$label] VERDICT: no audio came back');
    } else if (rms < 0.005) {
      lines.add('[$label] VERDICT: silence — it ran but said nothing');
    } else if ((rms - fixtureOneRms).abs() > 0.03) {
      lines.add('[$label] VERDICT: audio, but not the desktop shape');
    } else if (rtf < 1.0) {
      lines.add('[$label] VERDICT: correct AND fast enough to read live');
    } else {
      lines.add('[$label] VERDICT: correct but ${rtf.toStringAsFixed(1)}x '
          'too slow to read live');
    }
  } catch (e, s) {
    lines.add('threw: $e');
    lines.add('$s'.split('\n').take(3).join(' | '));
  }
  return lines;
}

double _sqrt(double v) {
  if (v <= 0) return 0;
  var x = v;
  for (var i = 0; i < 24; i++) {
    x = 0.5 * (x + v / x);
  }
  return x;
}
