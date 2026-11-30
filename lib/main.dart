import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path_provider/path_provider.dart';

import 'core/settings.dart';
import 'core/store.dart';
import 'core/voice/voice_store.dart';
import 'ui/shelf_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _startBackgroundAudio();
  await _configureAudio();
  final root = await getApplicationDocumentsDirectory();
  final settings = await Settings.load(root);
  final library = Library(root);
  await library.load();
  // A quick read is cleared when its reader closes. If the app was killed
  // while one was open, nobody cleared it — so it is cleared here, before
  // it can be mistaken for a book anyone meant to keep.
  await library.sweepQuickReads();
  // A book that crossed 95% while the app was closed should be filed.
  for (final b in library.books) {
    library.maybeAutocomplete(b);
  }
  await library.save();
  // The app ships with one voice inside it. Unpacking it here — before
  // anything can ask to read aloud — means a fresh install can speak with
  // no download and no connection.
  unawaited(_unpackBundledVoice(root, settings));
  runApp(GrimmicApp(settings: settings, library: library, root: root));
}

/// Copy the built-in voice out of the app and into the voice folder.
///
/// 79 MB of file copying, so it runs off the launch path rather than
/// holding the shelf up: nothing needs it until something is read aloud,
/// and after the first run it finds the voice already there and returns.
Future<void> _unpackBundledVoice(Directory root, Settings settings) async {
  try {
    final store = VoiceStore(root);
    final unpacked = await store.unpackBundled(
      load: (path) async => (await rootBundle.load(path)).buffer.asUint8List(),
    );
    if (unpacked) debugPrint('unpacked the built-in voice');
    // Unpacking it is not the same as READING in it. A fresh install has
    // no voice chosen, and the reader gives up on an empty key and stays
    // on the system voice — so the app shipped 79 MB of narrator and then
    // read aloud in Siri's voice until someone went and picked it by hand.
    if (settings.voice.isEmpty) {
      settings.update((s) => s.voice = VoiceStore.bundledKey);
      await settings.flush();
      debugPrint('chose the built-in voice for a fresh install');
    }
    store.close();
  } catch (e) {
    // A reader with no built-in voice can still download one; a crash at
    // launch would leave them with no app at all.
    debugPrint('could not unpack the built-in voice: $e');
  }
}

/// Put the narration in a foreground media service.
///
/// Without this the reading is just an app making noise: Android stops it
/// within seconds of the screen going off, and there is nothing on the lock
/// screen to pause it with. An audiobook that only plays while you are
/// looking at it is not an audiobook.
Future<void> _startBackgroundAudio() async {
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.daffydabz.grimmic.reading',
      androidNotificationChannelName: 'Reading aloud',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      preloadArtwork: true,
    );
  } catch (e) {
    // no service on this platform, or it is already running: the reading
    // still works, it just will not survive the screen going off
    debugPrint('background audio unavailable: $e');
  }
}

/// Tell the OS this app reads aloud.
///
/// Without a session the narration is treated as a game sound effect: it
/// does not duck for a satnav, does not pause for a phone call, and does
/// not come back afterwards. `speech` is the right category — it is what
/// tells Android to duck rather than stop, and iOS to mix politely.
Future<void> _configureAudio() async {
  try {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
    // A call, an alarm or another app taking over: stop cleanly rather
    // than talking underneath it.
    session.interruptionEventStream.listen((event) {
      if (event.begin) _onInterrupted?.call(event.type);
    });
    session.becomingNoisyEventStream.listen((_) {
      // headphones pulled out — nobody wants a book read to the room
      _onInterrupted?.call(AudioInterruptionType.pause);
    });
  } catch (_) {
    // no audio session on this platform: narration still works
  }
}

/// Claim the audio, or let it go.
///
/// Configuring a session says what KIND of audio this is; it does not ask
/// for it. Without asking, Android never tells anyone else to duck for the
/// reading and never tells the reading to stop for a call — the
/// interruption stream that main() listens to simply stays silent. The
/// neural voices go through just_audio, which claims focus itself; the
/// system voice does not, and that is the path this covers.
Future<void> claimAudio(bool active) async {
  try {
    final session = await AudioSession.instance;
    await session.setActive(active);
  } catch (_) {
    // no session on this platform: the reading is unaffected
  }
}

/// Set by the reader while it is on screen.
void Function(AudioInterruptionType type)? _onInterrupted;

set onAudioInterrupted(void Function(AudioInterruptionType)? cb) =>
    _onInterrupted = cb;

class GrimmicApp extends StatefulWidget {
  const GrimmicApp({
    super.key,
    required this.settings,
    required this.library,
    required this.root,
  });

  final Settings settings;
  final Library library;
  final Directory root;

  @override
  State<GrimmicApp> createState() => _GrimmicAppState();
}

class _GrimmicAppState extends State<GrimmicApp> {
  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_onSettings);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final t = themeByName(widget.settings.theme);
    return MaterialApp(
      title: 'Grimmic',
      debugShowCheckedModeBanner: false,
      theme: materialTheme(t),
      // There are no named routes in this app — the shelf IS the app. But
      // the platform can still push one: an incoming book arrives as a
      // VIEW intent and Flutter offers its URI up as a route name. With no
      // handler that path ends in a null check on a missing onUnknownRoute
      // and the app dies on the spot, which is a bad way to answer "open
      // this book". Anything unrecognised lands on the shelf instead, and
      // the book is collected the ordinary way through the intake channel.
      onUnknownRoute: (settings) => MaterialPageRoute(
        settings: settings,
        builder: (_) => ShelfScreen(
          settings: widget.settings,
          library: widget.library,
        ),
      ),
      home: ShelfScreen(
        settings: widget.settings,
        library: widget.library,
      ),
    );
  }
}
