/// Things that differ between the standard build and the kids' build.
///
/// One codebase, two shelves. The kids' tablet is a Fire HD 10 that lives in
/// a child's hands, and two things that are right for the grown-up build are
/// wrong there:
///
///   * Discover is a door out of the app to sixty thousand books nobody has
///     vetted. On a child's tablet the shelf should be exactly the books that
///     were put on it.
///   * Comics default to reading right-to-left, because they were built for
///     manga. Captain Underpants and Where's Waldo are Western picture books
///     and read left-to-right; opened the manga way they start at the end and
///     run backwards, which for a kid just looks broken.
///
/// Set at build time:
///     flutter build apk --release --dart-define=GRIMMIC_KIDS=true
///
/// Deliberately a `var` rather than a `const`: a compile-time constant cannot
/// be exercised by a test, and a flag that flips behaviour in two screens is
/// exactly the kind of thing that should be.
library;

const bool _kidsFromEnvironment = bool.fromEnvironment('GRIMMIC_KIDS');

/// True in the build made for a child's tablet.
bool kidsBuild = _kidsFromEnvironment;

/// Restore whatever the build was compiled with. For tests.
void resetBuildFlags() => kidsBuild = _kidsFromEnvironment;
