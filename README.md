# Grimmic Mobile

The phone and tablet version of [Grimmic](https://github.com/DaffyDabz/grimmic): an e-reader and an audiobook in
one. Read your ebooks page by page, like on a Nook or a Kindle, with your own font, size, spacing and colours; it works
just as well as a plain reader with the voice never turned on. Or have the book read aloud with neural voices running
entirely on the device, lighting up each sentence and word as it is spoken. It also has a comic viewer. A Flutter app
for Android and iOS that needs no PC, no account and no connection to read.

It is a rewrite rather than a port: the desktop app is Python and tkinter with Kokoro on an NVIDIA GPU, none of which
runs on a phone. The library format, the text clean-up rules, the catalog and the reading-mode design carry over; the
voices run through ONNX Runtime on the device, with espeak-ng turning text into phonemes.

**Status:** version 0.3.0 (build 2026.11.22.2); used daily on Android tablets and a sideloaded iPhone; not on any app store · **Visibility:** public · **License:** GPL-3.0 · **Last updated:** 2026-11-29

## Get it on your phone

Open **<https://daffysmods.com/builds/grimmic-mobile/>** on your phone, or use the links below. Both files are on the
[latest release](https://github.com/DaffyDabz/grimmic-mobile/releases/latest).

**Android (phones and tablets, Android 7 or newer, including Amazon Fire)**

1. Download [Grimmic.apk](https://github.com/DaffyDabz/grimmic-mobile/releases/latest/download/Grimmic.apk) (about 190 MB).
2. Tap the finished download. The first time, Android asks to allow installs from your browser: tap **Settings**,
   turn on **Allow from this source**, then go back.
3. Tap **Install**, then **Open**.

Updates install the same way, over the old version, and keep your books.

**iPhone and iPad (iOS 16 or newer)**

Apple only lets apps in through the App Store, so Grimmic goes on with **SideStore**, a free app store that installs
and re-signs apps with your own Apple ID, on the phone itself. Setting SideStore up needs a computer **once**
(Apple requires every iPhone to be paired once); after that there is no cable and no computer.

1. Set up SideStore once: follow <https://sidestore.io/> (Windows, Mac or Linux, about 10 minutes).
2. On the iPhone, open the Grimmic page and tap **Install with SideStore**, or tap **Add Grimmic to SideStore** to
   also get updates in SideStore (source: `https://raw.githubusercontent.com/DaffyDabz/grimmic-mobile/main/sidestore/source.json`).
3. Turn on Settings > Privacy & Security > **Developer Mode** if iOS asks.

A free Apple ID signs apps for 7 days; SideStore renews Grimmic on the phone in the background, and your library is
kept. No SideStore? [Sideloadly](https://sideloadly.io/) on a computer installs
[Grimmic.ipa](https://github.com/DaffyDabz/grimmic-mobile/releases/latest/download/Grimmic.ipa) over the cable instead.


## Contents

- [Get it on your phone](#get-it-on-your-phone)
- [Features](#features)
- [Requirements](#requirements)
- [Install](#install)
- [Run](#run)
- [Configuration](#configuration)
- [How it works](#how-it-works)
- [Project layout](#project-layout)
- [Development](#development)
- [Coming soon](#coming-soon)
- [Recent changes](#recent-changes)
- [Related repositories](#related-repositories)
- [Credits and license](#credits-and-license)

## Features

**Reading and listening**

- Two modes: **Mimic** (read aloud; the current sentence is lit and words tint as they are spoken) and **Grimoire**
  (a paged e-reader with page slider, tap or swipe to turn)
- Tap a line to read from it; long-press for Define, Highlight and Note; long-press and drag to select text
- A progress marker (the bookmark) that pins your place; the shelf's percentage follows what you actually heard or
  read, not what you peeked at
- Contents panel with Chapters, Notes and Marks, plus search inside the book
- Aa panel: four bundled book fonts (or the system font), size, spacing, margins, reading speed, four themes
  (Midnight, Paper, Ink, Nord), and your own colours for page text, the sentence being read, the bookmark and highlights
- Narration clean-up shared with the desktop: Gutenberg headers and licence, page numbers and similar clutter are left
  out; abbreviations and numbers are spoken in full; comma and semicolon pauses are real silences
- Background playback with lock-screen controls; the screen stays on while reading
- Dictionary lookups ([Free Dictionary API](https://dictionaryapi.dev/)), cached for offline use
- Quick Read: paste or type anything to hear it

**Voices, all on the device**

- A [Piper](https://huggingface.co/rhasspy/piper-voices) voice ships inside the app (`en_US-libritts_r-medium`,
  trained on audiobook recordings, with 904 narrators to choose from; six are pinned to the front of the picker), so
  a fresh install reads aloud with no download
- More Piper voices can be downloaded in the app
- Kokoro (`bm_lewis`, the desktop's voice) as an optional download of about 310 MB, resumable and checked with SHA-256
- The phone's own system text-to-speech as a fallback
- English accents are included; other languages are greyed out because this build leaves out their pronunciation data

**Library and Discover**

- Shelves with progress, favourites and rank numbers; long-press a book to move or edit it
- Add EPUB, TXT, Markdown and CBZ files with Add Book, or open or share a book into Grimmic from another app
- Discover: free books from [Project Gutenberg](https://www.gutenberg.org/) through [Gutendex](https://gutendex.com/):
  a Top 100, genre rows, live search, an A-Z index of the whole catalog bundled in the app, and a built-in shelf that
  works offline. One tap downloads a book onto the shelf
- On iPhone, Grimmic's folder shows up in the Files app and in Finder file sharing

**Comics and picture books**

- CBZ comics and manga: tap or swipe to turn, pinch to zoom, right to left or left to right per book, press and hold
  to bookmark
- Picture books as two-page spreads on a wide landscape screen, with a per-book nudge for books whose pairing starts
  one page late

**Kids' build**

- A build flag (`--dart-define=GRIMMIC_KIDS=true`) hides Discover and reads comics left to right

## Requirements

| What | Version |
|---|---|
| Flutter | 3.44.9 stable (Dart 3.12.2). `pubspec.yaml` asks for Dart `^3.12.0`; `pubspec.lock` needs Flutter 3.44.0 or newer |
| Git | With submodules: espeak-ng is a submodule pinned to release 1.52.0 |
| Android build | Android SDK (built against platform `android-36` and build-tools `36.0.0`), the NDK and CMake (espeak-ng is compiled from C source during the build), JDK 17 or newer (built with Temurin 21). Gradle 9.1.0, Android Gradle Plugin 9.0.1 and Kotlin 2.3.20 come through the Gradle wrapper |
| Android device | Android 7.0 (API 24) or newer. Tested on Android 11 (an Amazon Fire tablet) and a Samsung tablet. The release APK is about 184 MB |
| iOS build | A Mac with Xcode, or the GitHub Actions workflow in `.github/workflows/ios.yml` (macOS 14 runner) |
| iPhone | iOS 16 or newer (ONNX Runtime needs it), so iPhone 8 and later |
| Internet | Only for Discover, the dictionary and voice downloads. Reading aloud works offline |

Key Dart packages, as constrained in `pubspec.yaml`: `flutter_onnxruntime ^1.8.3`, `just_audio ^0.9.42`,
`just_audio_background ^0.0.1-beta.17`, `audio_session ^0.1.25`, `flutter_tts ^4.2.0`, `archive ^4.0.2`,
`html ^0.15.5`, `file_picker ^8.1.7`, `http ^1.2.2`, `crypto ^3.0.6`, `path_provider ^2.1.5`,
`scrollable_positioned_list ^0.3.8`, `wakelock_plus ^1.5.2`, plus the local `espeak_ffi` plugin.

## Install

These steps build the Android app on a Windows PC, in PowerShell. They follow the project files, but they have only
ever been run on the author's own PC, never on a fresh one.

1. Install [Git](https://git-scm.com/download/win), [Flutter 3.44.9 stable](https://docs.flutter.dev/get-started/install/windows),
   a JDK 17 or newer (for example [Temurin](https://adoptium.net/)), and the Android SDK
   ([Android Studio](https://developer.android.com/studio) or the command-line tools). In the SDK Manager add
   Platform-Tools, Android SDK Platform 36, Build-Tools 36.0.0, **NDK (Side by side)** and **CMake**.
2. Point Flutter at the JDK and SDK, accept the Android licences yourself, and check:

   ```powershell
   flutter config --jdk-dir "<jdk-folder>" --android-sdk "<android-sdk-folder>"
   flutter doctor --android-licenses
   flutter doctor
   ```

3. Get the code with the espeak-ng submodule:

   ```powershell
   git clone --recurse-submodules https://github.com/DaffyDabz/grimmic-mobile.git
   cd grimmic-mobile
   git submodule status    # should show 4870adfa... packages/espeak_ffi/native/espeak-ng (1.52.0)
   ```

   Already cloned without it? Run `git submodule update --init --recursive`.

4. Check the bundled Piper voice is there (about 75 MB, stored in this repo):

   ```powershell
   Test-Path assets\tts\voices\en_US-libritts_r-medium.onnx
   ```

   If that says `False`, download it from the official Piper voices:

   ```powershell
   $ProgressPreference = 'SilentlyContinue'
   Invoke-WebRequest https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/libritts_r/medium/en_US-libritts_r-medium.onnx -OutFile assets\tts\voices\en_US-libritts_r-medium.onnx
   ```

5. Fetch the Dart packages:

   ```powershell
   flutter pub get
   ```

## Run

**Android, from the PC.** Turn on USB debugging on the phone or tablet, plug it in, then:

```powershell
flutter devices
flutter run --release
```

**Android APK to install yourself:**

```powershell
flutter build apk --release
adb install -r build\app\outputs\flutter-apk\app-release.apk
```

For the kids' build add `--dart-define=GRIMMIC_KIDS=true` to `flutter build apk`. A first build takes a few minutes
because it compiles espeak-ng. A build from this repo is signed with your own Android debug key, so it installs as a
separate copy from the released APK only after the released one is removed (see Configuration).

**iPhone, without a Mac.** The "iOS build check" workflow runs on GitHub when `lib/`, `ios/`, `packages/espeak_ffi/`
or `pubspec.yaml` change on a push, or by hand from the Actions tab. It checks that espeak-ng and the app compile for
iOS and uploads an unsigned `.ipa` as the artifact `Grimmic-iphone-unsigned-ipa`:

```powershell
gh run download <run-id> -n Grimmic-iphone-unsigned-ipa
```

Sideload it with [Sideloadly](https://sideloadly.io/) or [AltStore](https://altstore.io/) and an ordinary Apple ID,
then on the iPhone trust the developer under Settings > General > VPN & Device Management. With a free Apple ID the
signature lasts 7 days; re-sign the same `.ipa` with the same Apple ID and your library is kept.

**First steps in the app**

1. Press **+ Add Book** on the Library and pick EPUB, TXT, Markdown or CBZ files, or open **Discover** and tap a free
   classic.
2. Open a book. The bar's mode button switches between Mimic (read aloud) and Grimoire (paged).
3. Tap play, or tap any line to start reading from there. Pick a voice under **Reading voice**, in the reader's speaker
   button or in the Library's Settings.

Getting books onto a device: on Android use Add Book, or open or share an EPUB from a file manager or browser. From a
computer, copy books into the tablet's `Android/media/com.daffydabz.grimmic` folder (over USB, or with `adb push`);
the app shelves them by itself the next time it opens or comes back to the front, and a file copied again under the
same name replaces the book in place, keeping its place and bookmarks. On
Amazon Fire tablets, browse by the device's name in the file picker; the picker's "Downloads" shortcut can show an
empty folder there. On iPhone, open a book "in Grimmic" from the Files app or another app.

## Configuration

Settings are changed in the app (Aa panel, voice picker, Settings at the foot of the Library). Everything is kept in
the app's own documents folder:

| File or folder | What it holds |
|---|---|
| `settings.json` | Theme, typography, colours, reading speed, voice, pinned narrators, toggles. Same key names as the desktop's settings |
| `library.json` | Books, shelves, positions, bookmarks, highlights and notes, in the same format as the desktop library. This file *is* the shelf: a book file without an entry here does not show up |
| `library/`, `covers/` | Your books and their covers |
| `voices/` | Downloaded Piper voices and the Kokoro model |
| `dict_cache.json` | Dictionary answers already looked up |

Build-time settings:

| Setting | Where | Default |
|---|---|---|
| Kids' build | `--dart-define=GRIMMIC_KIDS=true` | off |
| Android app id | `android/app/build.gradle.kts` | `com.daffydabz.grimmic` |
| Release signing | `android/app/build.gradle.kts` | the debug key. Published APKs are re-signed afterwards with the project's release key (kept out of the repo), with a key-rotation record so devices that had a debug-key build update in place |
| Version and build id | `pubspec.yaml` and `lib/core/version.dart` | 0.3.0, build 2026.11.22.2 |

## How it works

- **Text.** `lib/core/loaders.dart` and `lib/core/textproc.dart` are ports of the desktop's loaders and text
  pipeline. Test fixtures generated by the desktop's own Python code check that both apps split a book into the same
  sentences, character for character.
- **Pages.** `lib/core/paginator.dart` treats pagination as a pure function of text, style and page size, measured a
  slice per frame so big books never freeze the screen, and cached per book.
- **Voice.** `lib/core/narrator.dart` walks the book sentence by sentence behind one `TtsEngine` interface. Piper and
  Kokoro run as ONNX models through `flutter_onnxruntime` on the CPU (`lib/core/kokoro/`, `lib/core/voice/`); both get
  their phonemes from espeak-ng, compiled into the app by the FFI plugin in `packages/espeak_ffi/`. The system voice
  goes through `flutter_tts`. A lookahead renders a few sentences ahead and no further, so a fast voice idles instead
  of draining the battery (and iOS does not stop background audio for heavy CPU use).
- **Audio.** One `just_audio` player for the whole app, with `just_audio_background` for the lock screen and
  `audio_session` for ducking and interruptions. Word highlighting uses the exact length of each rendered clip.
- **Library.** `lib/core/store.dart` keeps the same JSON as the desktop, written atomically. `lib/core/intake.dart`
  receives books opened or shared from other apps through a small Android channel in `MainActivity`.
- **Catalog.** `lib/core/catalog.dart` talks to Gutendex; `catalog_seed.dart` is a built-in shelf for offline use;
  `az_index.dart` reads the bundled A-Z index in `assets/catalog/az/`.

## Project layout

| Path | What lives there |
|---|---|
| `lib/main.dart` | App start: data folder, audio session, theme |
| `lib/core/` | Everything that is not UI: loaders, text pipeline, paginator, narrator, store, settings, catalog, dictionary, comics, spreads, version |
| `lib/core/kokoro/` | ONNX sessions for Kokoro and Piper, tokenizer, espeak phonemizer, model download, audio output |
| `lib/core/voice/` | Voice catalogue, engine choice, lookahead, narrator list, downloaded voices |
| `lib/ui/` | Screens: Library, reader (Mimic and Grimoire), Discover, A-Z, contents sheet, comics, voice picker, themes |
| `packages/espeak_ffi/` | Flutter FFI plugin that builds espeak-ng (submodule in `native/espeak-ng`) for Android and iOS |
| `assets/tts/` | Kokoro `bm_lewis` voice and vocabulary, the bundled Piper voice and its config, Piper's voice list, narrator list, trimmed English espeak-ng data |
| `assets/catalog/az/` | The bundled A-Z index of Project Gutenberg, one file per letter |
| `assets/fonts/` | Crimson Text, Spectral, PT Serif and Cardo, with their licence files |
| `assets/brand/` | The app icon |
| `android/`, `ios/` | Platform projects. `web/` is Flutter's template and is not supported (the voices need native code) |
| `test/` | 63 test files and their fixtures |
| `tool/gen_az_index.py` | Rebuilds the A-Z index from Gutenberg's catalog (standard-library Python only) |
| `.github/workflows/ios.yml` | iOS compile check and unsigned `.ipa` |

## Development

```powershell
flutter analyze
flutter test
```

Many tests use a real book as a fixture that is not in the repo: save the EPUB of Project Gutenberg ebook #55,
*The Wonderful Wizard of Oz* (<https://www.gutenberg.org/ebooks/55>), as `test\fixtures\book.epub`. The expected
outputs were made from the edition last updated on 2024-12-29, so a newer Gutenberg update can make the loader
tests differ. `test/version_test.dart` also compares the version with the desktop app, but only where the desktop
checkout sits at the path written in that test; elsewhere that check is skipped.

Before a release, refresh the A-Z index (`python tool/gen_az_index.py` from the repo root) and bump the version in
`pubspec.yaml`, `lib/core/version.dart` and the desktop's `reader/version.py` together.

Releases: [GitHub releases](https://github.com/DaffyDabz/grimmic-mobile/releases) carry `Grimmic.apk` (signed with the
release key) and `Grimmic.ipa` (unsigned, from the "iOS build check" workflow, for sideloading).

## Coming soon

> Keep this list current: when an item ships, move it to Recent changes with the date, then add what is next.

- [ ] Put back books whose file is on the device but whose library entry is missing (the desktop already does this)
- [ ] "Read as a picture book" on the phone; today an illustrated EPUB is converted on the desktop and copied over as CBZ
- [ ] A way to hide the picture beside the text, and to choose how much of the screen it takes
- [ ] Share selected text from another app straight into Quick Read
- [ ] PDF books (the desktop reads them; the phone does not yet)
- [ ] Non-English voices, which need the espeak-ng pronunciation data this build leaves out
- [ ] Kokoro fast enough to read live on a mid-range tablet (it renders slower than real time there, so Piper is the default)
- [ ] Sync reading positions with the desktop app
- [ ] Update `sidestore/source.json` with each release, so SideStore offers the new version on the phone
- [ ] Google Play listing
- [ ] New Library screenshots showing free Project Gutenberg books

## Recent changes

- 2026-11-29 iPhone installs from the phone: a SideStore source (`sidestore/source.json`) and Install with SideStore
  links on the download page; a computer is needed only once, to set SideStore up
- 2026-11-29 Public, under GPL-3.0. First release: Android APK signed with a real release key, and an iPhone
  `.ipa` for sideloading; download page at daffysmods.com
- 2026-11-22 A book that begins straight on its first chapter now opens on that chapter, not the second; build id
  2026.11.22.2
- 2026-11-22 An EPUB's pictures are shown beside the text while it is read aloud (left half in landscape, top of
  the screen in portrait; tap a picture to see it full screen), following the sentence being read
- 2026-11-22 Books copied from a computer into the app's `Android/media` folder are shelved by themselves; build id
  2026.11.22.1
- 2026-10-04 README rewritten as a full guide (install, run, configuration, coming soon)
- 2026-08-20 Picture books shown as two-page spreads on a wide landscape screen, with a per-book nudge
- 2026-08-20 Build id 2026.08.20.2, matching the desktop app
- 2026-08-17 iOS no longer stops background reading for CPU use; pages no longer drop a line at the break; colour
  options in the Aa panel
- 2026-08-12 On iPhone, Grimmic's folder appears in Files and Finder so books can be added from a computer
- 2026-08-12 iPhone builds: espeak-ng compiled for iOS, iOS 16 minimum, unsigned `.ipa` from GitHub Actions for
  sideloading, the Grimmic icon
- 2026-08-12 Comics (CBZ), a Piper voice inside the app so a fresh install reads with no download, one audio player
  for everything
- 2026-08-11 Discover gets a Top 100 and the whole alphabet; the bookmark pins your place; the reader bar matches the
  desktop

## Related repositories

- [grimmic](https://github.com/DaffyDabz/grimmic): the Windows desktop app (Python, Kokoro on the GPU) whose library
  format, text rules and design this app shares

## Credits and license

- [espeak-ng](https://github.com/espeak-ng/espeak-ng) 1.52.0, **GPL-3.0-or-later**. Compiled into the app from the
  submodule in `packages/espeak_ffi/native/espeak-ng` (license text: `COPYING` in that folder); a trimmed set of its
  English data files is in `assets/tts/espeak-data/`
- [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) by hexgrad, Apache-2.0: the `bm_lewis` voice and vocabulary
  in `assets/tts/`; the model itself is downloaded from the [kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx)
  releases (MIT)
- [Piper](https://github.com/rhasspy/piper) voices from [rhasspy/piper-voices](https://huggingface.co/rhasspy/piper-voices);
  each voice's `MODEL_CARD` gives its license. The bundled `libritts_r` voice is trained on the LibriTTS-R dataset
  (CC BY 4.0)
- [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) through
  [flutter_onnxruntime](https://pub.dev/packages/flutter_onnxruntime) (MIT)
- [Flutter](https://flutter.dev/) (BSD-3-Clause) and these packages: [just_audio](https://pub.dev/packages/just_audio),
  [just_audio_background](https://pub.dev/packages/just_audio_background),
  [audio_session](https://pub.dev/packages/audio_session), [flutter_tts](https://pub.dev/packages/flutter_tts),
  [archive](https://pub.dev/packages/archive), [html](https://pub.dev/packages/html) and
  [file_picker](https://pub.dev/packages/file_picker) (all MIT); [path](https://pub.dev/packages/path),
  [path_provider](https://pub.dev/packages/path_provider), [http](https://pub.dev/packages/http),
  [crypto](https://pub.dev/packages/crypto), [scrollable_positioned_list](https://pub.dev/packages/scrollable_positioned_list)
  and [wakelock_plus](https://pub.dev/packages/wakelock_plus) (all BSD-3-Clause)
- Fonts: Crimson Text, Spectral, PT Serif and Cardo, SIL Open Font License 1.1 (license files in `assets/fonts/`)
- Books and catalog data from [Project Gutenberg](https://www.gutenberg.org/) (most of its books are public domain in
  the US; check the licence inside each book) through [Gutendex](https://gutendex.com/); definitions from the
  [Free Dictionary API](https://dictionaryapi.dev/)

**License.** Grimmic Mobile is licensed under the **GNU General Public License v3.0** (see `LICENSE`), because it
links espeak-ng, which is GPL-3.0 with no linking exception. You may use, share and change it under those terms; anyone
who passes on a build must offer its complete source code too. Third-party parts keep their own licenses, listed above.
Apple's App Store terms are widely considered incompatible with GPL-3.0, which is one reason the iPhone build is
sideloaded for now.
