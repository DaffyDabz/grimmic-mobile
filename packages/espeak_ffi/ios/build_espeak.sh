#!/bin/bash
# Build espeak-ng as a static library for whichever iOS platform Xcode is
# currently building.
#
# CocoaPods compiles the little FFI shim from Classes/, but it cannot
# build espeak-ng itself: that is 83 MB of C with its own CMake project.
# Without this the shim compiled with HAVE_ESPEAK undefined, every one of
# its four functions returned -1, and the app fell back to the system
# voice while carrying a 75 MB narrator it could not phonemise for.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/../src"
OUT="$HERE/.espeak-build/${PLATFORM_NAME:-iphoneos}"
LIB="$OUT/lib/libespeak-ng.a"

if [ -f "$LIB" ]; then
  echo "espeak-ng already built for ${PLATFORM_NAME:-iphoneos}"
  exit 0
fi

# espeak-ng reads its phoneme tables with glibc's endian macros. Apple has
# the same operations under different names.
SHIM="-include libkern/OSByteOrder.h"
for n in 16 32 64; do
  SHIM="$SHIM -Dle${n}toh=OSSwapLittleToHostInt${n}"
  SHIM="$SHIM -Dbe${n}toh=OSSwapBigToHostInt${n}"
  SHIM="$SHIM -Dhtole${n}=OSSwapHostToLittleInt${n}"
  SHIM="$SHIM -Dhtobe${n}=OSSwapHostToBigInt${n}"
done

SYSTEM_NAME=iOS
if [ "${PLATFORM_NAME:-iphoneos}" = "iphonesimulator" ]; then
  SYSTEM_NAME=iOS
fi

cmake -S "$SRC" -B "$OUT" -G Xcode \
  -DCMAKE_SYSTEM_NAME=$SYSTEM_NAME \
  -DCMAKE_OSX_ARCHITECTURES="${ARCHS:-arm64}" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}" \
  -DCMAKE_OSX_SYSROOT="${PLATFORM_NAME:-iphoneos}" \
  -DBUILD_SHARED_LIBS=OFF \
  -DUSE_SPEECHPLAYER=OFF -DUSE_MBROLA=OFF -DUSE_LIBSONIC=OFF -DUSE_LIBPCAUDIO=OFF -DUSE_ASYNC=OFF \
  -DBUILD_TESTING=OFF -DESPEAK_BUILD_MANPAGES=OFF \
  -DCMAKE_MACOSX_BUNDLE=OFF \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY="" \
  -DCMAKE_C_FLAGS="$SHIM"

cmake --build "$OUT" --config Release --target espeak-ng

# espeak-ng is not one library. It links its own bundled Unicode
# database (libucd.a) and whatever else its CMake decides on, and naming
# them by hand is how the app ended up short of _ucd_toupper at link
# time. Everything static that came out gets merged into ONE archive, so
# the pod links a single -lespeak-ng and cannot be missing a piece.
mkdir -p "$OUT/lib"
# macOS ships bash 3.2, which has no mapfile
parts=()
while IFS= read -r a; do parts+=("$a"); done < <(
  find "$OUT" -name '*.a' ! -path "$OUT/lib/*" | sort -u)
if [ ${#parts[@]} -eq 0 ]; then
  echo "espeak-ng did not produce a static library" >&2
  exit 1
fi
echo "merging ${#parts[@]} archives:"
printf '  %s
' "${parts[@]}"
libtool -static -o "$LIB" "${parts[@]}"
echo "built $LIB"
lipo -info "$LIB" || true
