/// Differential test: the Dart parser must agree with the DESKTOP parser,
/// character offset for character offset.
///
/// The fixtures in test/fixtures/textproc.json were produced by running
/// reader/textproc.py over the same inputs, including 20 KB of a real book.
/// Checking against the reference implementation is the only way to know the
/// port is faithful — asserting against my own expectations would just test
/// that I am consistent with myself.
library;
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/textproc.dart';

void main() {
  final file = File('test/fixtures/textproc.json');
  final cases = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

  group('matches the desktop parser', () {
    for (final entry in cases.entries) {
      final name = entry.key;
      final data = entry.value as Map<String, dynamic>;
      final raw = data['raw'] as String;
      final wantDisplay = data['display'] as String;
      final wantSents = (data['sentences'] as List).cast<Map<String, dynamic>>();

      test(name, () {
        final doc = parseDocument(raw);

        expect(doc.display, wantDisplay,
            reason: 'display text differs for "$name"');
        expect(doc.sentences.length, wantSents.length,
            reason: 'sentence count differs for "$name"');

        for (var i = 0; i < wantSents.length; i++) {
          final want = wantSents[i];
          final got = doc.sentences[i];
          expect(got.start, want['start'], reason: '$name sentence $i start');
          expect(got.end, want['end'], reason: '$name sentence $i end');
          expect(got.text, want['text'], reason: '$name sentence $i text');
          expect(got.isHeading, want['is_heading'],
              reason: '$name sentence $i is_heading');
          expect(got.block, want['block'], reason: '$name sentence $i block');
          expect(got.pauseAfter, closeTo(want['pause_after'] as num, 1e-6),
              reason: '$name sentence $i pause');
          expect(got.speak, want['speak'], reason: '$name sentence $i speak');

          // the span must actually address its own text in the display string
          expect(doc.display.substring(got.start, got.end), got.text,
              reason: '$name sentence $i span does not address its text');
        }
      });
    }
  });

  test('spans never overlap and always advance', () {
    for (final entry in cases.entries) {
      final doc = parseDocument(
          (entry.value as Map<String, dynamic>)['raw'] as String);
      for (var i = 0; i + 1 < doc.sentences.length; i++) {
        expect(doc.sentences[i].end <= doc.sentences[i + 1].start, isTrue,
            reason: '${entry.key}: sentence $i overlaps the next');
      }
    }
  });
}
