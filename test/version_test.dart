/// The build string has one job: prove two devices run the same thing.
///
/// It is worthless the moment anything disagrees with it. That already
/// happened once — lib/core/version.dart said 0.2.0 while pubspec.yaml still
/// said 0.1.0, so the tablet's package reported a version the app denied.
/// These tests make that a failure rather than something noticed later.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/version.dart';

void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();

  /// `version: 0.2.0+2` -> ('0.2.0', '2')
  (String, String?) pubspecVersion() {
    final m = RegExp(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?\s*$',
            multiLine: true)
        .firstMatch(pubspec);
    expect(m, isNotNull, reason: 'pubspec.yaml has no version line');
    return (m!.group(1)!, m.group(2));
  }

  test('pubspec agrees with the version the app shows', () {
    final (v, _) = pubspecVersion();
    expect(v, appVersion,
        reason: 'pubspec.yaml and lib/core/version.dart must match — the '
            'package version is what Android reports, the other is what the '
            'reader is told, and a mismatch makes the build number a lie');
  });

  test('there is an Android versionCode', () {
    final (_, code) = pubspecVersion();
    expect(code, isNotNull,
        reason: 'without +N every build reports versionCode 1 and Android '
            'may refuse the upgrade');
  });

  test('the build id is dated and specific', () {
    expect(RegExp(r'^\d{4}\.\d{2}\.\d{2}\.\d+$').hasMatch(buildId), isTrue,
        reason: 'expected YYYY.MM.DD.N, got "$buildId"');
  });

  test('the line shown in Options carries both parts', () {
    expect(versionLine, contains(appVersion));
    expect(versionLine, contains(buildId));
  });

  test('it matches the desktop, which is the whole point', () {
    // The desktop is a separate repo, so this only runs where it exists:
    // set GRIMMIC_DESKTOP to its folder, or check it out beside this one.
    final desktop = Platform.environment['GRIMMIC_DESKTOP'] ?? '../grimmic';
    final f = File('$desktop/reader/version.py');
    if (!f.existsSync()) {
      markTestSkipped('desktop checkout not present');
      return;
    }
    final py = f.readAsStringSync();
    String pick(String name) =>
        RegExp('$name\\s*=\\s*"([^"]+)"').firstMatch(py)?.group(1) ?? '';
    expect(pick('APP_VERSION'), appVersion,
        reason: 'desktop and phone disagree on the version');
    expect(pick('BUILD_ID'), buildId,
        reason: 'desktop and phone disagree on the build — the string exists '
            'precisely so these two can be compared');
  });
}
