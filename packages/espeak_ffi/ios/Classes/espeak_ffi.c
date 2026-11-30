// The podspec compiles `Classes/**/*`, and CocoaPods will not follow a
// relative path out of the pod — so this forwards to the one copy of the
// source that Android also builds. Without this file the pod compiled
// nothing at all and every FFI symbol was missing at link time.
//
// This shim is only half the job: it gives iOS the four functions Dart
// calls, but they call into espeak-ng, which is built here by upstream
// CMake and not by CocoaPods. Linking that is the open question the
// `ios build check` workflow exists to answer.
#include "../../src/espeak_ffi.c"
