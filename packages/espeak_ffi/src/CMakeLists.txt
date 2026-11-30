# Builds espeak-ng for the device, and a thin shim over it.
#
# espeak-ng's own Android build does exactly this — add_subdirectory on the
# project root — so the upstream CMake is used as it stands rather than a
# hand-rolled file list that would rot at the next upstream change. What we
# do NOT do is build its `data` target: that compiles the dictionaries by
# RUNNING the freshly built binary, which cannot work when cross-compiling.
# The data is prebuilt and shipped as an asset instead.
cmake_minimum_required(VERSION 3.10)

project(espeak_ffi_library VERSION 0.0.1 LANGUAGES C)

set(ESPEAK_SRC "${CMAKE_CURRENT_SOURCE_DIR}/../native/espeak-ng")

if (EXISTS "${ESPEAK_SRC}/CMakeLists.txt")
  # Only the phonemizer is wanted. Everything that plays audio, converts
  # sample rates or shells out to another synthesiser is dead weight here:
  # the app never asks espeak to make a sound, only to say which sounds a
  # sentence is made of.
  # Shared on Android, where the .so ships beside the app and the loader
  # finds it. STATIC on Apple: an iOS app embeds and signs every dylib it
  # carries, which a CocoaPods script phase has no business doing — and
  # the FORCE here quietly overrode -DBUILD_SHARED_LIBS=OFF on the command
  # line, so the iOS build produced a dylib nothing linked and the app
  # shipped with a stub espeak.
  if (APPLE)
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  else()
    set(BUILD_SHARED_LIBS ON CACHE BOOL "" FORCE)
  endif()
  # speechPlayer is a synthesiser written in C++, and the app never asks
  # espeak to make a sound — only to say which sounds a sentence is made
  # of. Leaving it on dragged libc++ into the link, which on iOS failed
  # outright: operator new and the __cxa_ personality symbols, unresolved.
  set(USE_SPEECHPLAYER OFF CACHE BOOL "" FORCE)
  set(USE_MBROLA OFF CACHE BOOL "" FORCE)
  set(USE_LIBSONIC OFF CACHE BOOL "" FORCE)
  set(USE_LIBPCAUDIO OFF CACHE BOOL "" FORCE)
  set(USE_ASYNC OFF CACHE BOOL "" FORCE)
  set(ESPEAK_BUILD_MANPAGES OFF CACHE BOOL "" FORCE)
  set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
  set(ESPEAK_COMPAT OFF CACHE BOOL "" FORCE)

  add_subdirectory("${ESPEAK_SRC}" espeakng EXCLUDE_FROM_ALL)
  set(HAVE_ESPEAK ON)
endif()

add_library(espeak_ffi SHARED
  "espeak_ffi.c"
)

set_target_properties(espeak_ffi PROPERTIES
  PUBLIC_HEADER espeak_ffi.h
  OUTPUT_NAME "espeak_ffi"
)

target_compile_definitions(espeak_ffi PUBLIC DART_SHARED_LIB)

if (HAVE_ESPEAK)
  target_compile_definitions(espeak_ffi PRIVATE HAVE_ESPEAK=1)
  target_include_directories(espeak_ffi PRIVATE "${ESPEAK_SRC}/src/include")
  target_link_libraries(espeak_ffi PRIVATE espeak-ng)
endif()

if (ANDROID)
  # Support Android 15 16k page size
  target_link_options(espeak_ffi PRIVATE "-Wl,-z,max-page-size=16384")
endif()
