/// What build this is.
///
/// The point of it is comparison: two devices, one shelf, and no way to tell
/// whether the tablet is running what the desktop is running. So the string
/// is written by hand and changed in BOTH apps together — desktop
/// reader/version.py and this file — and it means nothing unless they match.
/// An automatic version (git hash, build timestamp) would differ between the
/// two by construction and answer the wrong question.
///
/// Shown only in Options. It is a serial number, not a feature.
library;

const String appVersion = '0.3.0';

/// Bump the last part for a rebuild on the same day.
const String buildId = '2026.11.22.2';

String get versionLine => 'Grimmic $appVersion  ·  build $buildId';
