# espeak_ffi

A small Flutter FFI plugin that builds [espeak-ng](https://github.com/espeak-ng/espeak-ng) for Android and iOS and
exposes only what Grimmic needs: turning text into phonemes for the Kokoro and Piper voices.

- `src/` is the C shim (`espeak_ffi.c`) and its CMake build.
- `native/espeak-ng/` is espeak-ng itself, as a git submodule pinned to release 1.52.0
  (commit `4870adfa25b1a32b4361592f1be8a40337c58d6c`). Fetch it with
  `git submodule update --init --recursive`, or clone espeak-ng into that folder and check out that commit.
- `ios/build_espeak.sh` builds the static library for iOS.

espeak-ng is GPL-3.0 with no linking exception. It is kept in this separate package so it can be swapped for a
differently licensed phonemizer by removing one dependency. If you distribute a build that includes it, the GPL-3.0
applies to that build.
