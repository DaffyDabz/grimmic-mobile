/// The reader. Grimoire = paged, like a Nook. Tap the edges to turn.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/dictionary.dart';
import '../core/kokoro/audio_sink.dart' show NowPlaying, onRemoteTransport;
import '../core/loaders.dart';
import '../core/narrator.dart';
import '../core/paginator.dart';
import '../core/pictures.dart';
import '../core/settings.dart';
import '../core/kokoro/kokoro_tts.dart';
import '../core/voice/engine_factory.dart';
import '../core/voice/piper_tts.dart';
import '../core/voice/voice_store.dart';
import '../core/store.dart';
import '../core/textproc.dart';
import '../main.dart' show claimAudio, onAudioInterrupted;
import 'chapters_sheet.dart';
import 'mode_glyph.dart';
import 'voice_screen.dart';
import 'highlight_text.dart';
import 'mimic_view.dart';
import 'theme.dart';

/// How a book file becomes a [Document].
///
/// Unzipping, parsing and segmenting a whole book takes long enough to drop
/// frames, and a bare `Future` stays on the UI isolate — so this runs on a
/// background one. None of it touches dart:ui, so it can.
///
/// It is a replaceable hook because a widget test drives a fake clock and
/// can never observe a real isolate finishing; tests swap in the direct
/// call. See [parseBookInline].
Future<Document> Function(String path, {bool trim, bool dropPublisher})
    bookLoader = _parseOnIsolate;

Future<Document> _parseOnIsolate(String path,
        {bool trim = true, bool dropPublisher = true}) =>
    Isolate.run(() => parseDocument(
        loadFile(File(path), trim: trim, dropPublisher: dropPublisher)));

/// The same work, on this isolate. For tests.
Future<Document> parseBookInline(String path,
        {bool trim = true, bool dropPublisher = true}) async =>
    parseDocument(
        loadFile(File(path), trim: trim, dropPublisher: dropPublisher));

/// The pictures in an epub, each tied to its place in [display].
///
/// On a background isolate for the same reason as the book itself, and
/// inline whenever a test has swapped the book loader for the inline one.
Future<List<BookPicture>> _picturesFor(String path, String display) =>
    identical(bookLoader, _parseOnIsolate)
        ? Isolate.run(() => placePictures(findPictures(path), display))
        : Future.sync(() => placePictures(findPictures(path), display));

/// Books already measured, by book and layout.
///
/// Pagination lived in the reader's own state, so closing a book and
/// opening it again paid the whole cost over. Two entries: the book being
/// read, and the one read before it.
final Map<String, Pagination> _measured = {};

void _remember(String key, Pagination pages) {
  _measured.remove(key);
  _measured[key] = pages;
  while (_measured.length > 2) {
    _measured.remove(_measured.keys.first);
  }
}

/// Forget everything measured. For tests, which must not see one another's
/// books.
void forgetMeasuredPages() => _measured.clear();

/// Whether the book is measured a slice at a time.
///
/// False in widget tests: slicing schedules a frame per slice, so
/// `pumpAndSettle` never settles, and a test about the pen or the
/// dictionary should not have to know the book is still being measured.
/// Same shape as [bookLoader], and there for the same reason.
bool sliceMeasuring = true;

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.settings,
    required this.library,
    required this.book,
    this.engine,
    this.dictionary,
  });

  final Settings settings;
  final Library library;
  final Book book;

  /// Injectable so tests can narrate without a platform channel.
  final TtsEngine? engine;

  /// Injectable so tests can look words up without a network.
  final Dictionary? dictionary;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

/// Collapses a burst of calls into one, after things go quiet.
class _Debounce {
  _Debounce(this.delay);
  final Duration delay;
  Timer? _timer;

  void run(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void cancel() => _timer?.cancel();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  Document? _doc;
  Pagination? _pages;
  int _page = 0;

  /// The book's pictures in reading order, each with its place in the text.
  /// Empty for a book that has none, and the page is laid out as it always
  /// was.
  List<BookPicture> _pictures = const [];
  PictureShelf? _shelf;
  String _error = '';
  bool _chrome = true; // bars visible
  int _turnDir = 1; // which way the last turn went, for the animation
  late final Narrator _narrator;

  GrimmicTheme get t => themeFor(widget.settings);
  bool get _grimoire => widget.settings.isGrimoire;

  @override
  void initState() {
    super.initState();
    _narrator = Narrator(widget.engine ?? SystemTts());
    _narrator.addListener(_onNarrator);
    if (widget.engine == null) _adoptChosenVoice();
    WidgetsBinding.instance.addObserver(this);
    // a call, an alarm, or the headphones coming out
    onAudioInterrupted = (_) {
      // Ignore what we caused ourselves. Releasing focus when the reading
      // stops can come straight back as an interruption, and pausing on it
      // would stop the book a moment after it started.
      final since = DateTime.now().difference(_focusChangedAt);
      if (since < const Duration(milliseconds: 800)) return;
      if (_narrator.state == NarratorState.playing) _narrator.pause();
    };
    // the lock screen, the notification, a headphone button
    onRemoteTransport = _narrator.noteRemoteTransport;
    NowPlaying.title = widget.book.title;
    NowPlaying.author = widget.book.author;
    final cover = widget.book.cover.isEmpty
        ? null
        : File(widget.library.coverPath(widget.book));
    NowPlaying.art =
        cover != null && cover.existsSync() ? Uri.file(cover.path) : null;
    _load();
  }

  @override
  void dispose() {
    onAudioInterrupted = null;
    onRemoteTransport = null;
    if (_hasAudio) unawaited(claimAudio(false));
    _awakeLease?.cancel();
    WakelockPlus.disable();
    _flush.cancel();
    _saveNow(); // an hour of listening must not die with the screen
    WidgetsBinding.instance.removeObserver(this);
    _narrator.removeListener(_onNarrator);
    _narrator.dispose();
    _shelf?.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // backgrounded is the last moment we are certain to get
    if (state != AppLifecycleState.resumed) _saveNow();
  }

  void _onNarrator() {
    if (!mounted) return;
    setState(() {});
    _keepScreenOn();
    _claimAudio();
    _describeForTheLockScreen();
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    if (_narrator.state == NarratorState.playing) {
      // narration is reading progress too
      widget.book.position = _narrator.index;
      widget.book.anchor = Library.anchorFor(d, _narrator.index);
      if (_narrator.index > widget.book.furthest) {
        widget.book.furthest = _narrator.index;
      }
      _saveSoon();
    } else if (_narrator.state == NarratorState.idle &&
        _narrator.index >= d.sentences.length - 1 &&
        widget.book.furthest >= d.sentences.length - 1) {
      _finished();
    }
    if (_narrator.error.isNotEmpty && _narrator.error != _reportedError) {
      _reportedError = _narrator.error;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not read that aloud: ${_narrator.error}'),
        backgroundColor: t.panel,
      ));
    }
  }

  String _reportedError = '';
  bool _announcedFinish = false;

  bool _hasAudio = false;

  /// Ask for the audio while reading, and give it back when not.
  ///
  /// Configuring a session says what KIND of audio this is; it does not
  /// claim it. Without claiming it nothing ducks for the reading and, more
  /// to the point, nothing tells the reading to stop for a phone call — the
  /// interruption handler above was listening to a stream that never
  /// carried anything.
  DateTime _focusChangedAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _claimAudio() {
    final want = _narrator.state == NarratorState.playing;
    if (want == _hasAudio) return;
    _hasAudio = want;
    _focusChangedAt = DateTime.now();
    unawaited(claimAudio(want));
  }

  bool _awake = false;

  /// Keep the screen on while the words are being followed.
  ///
  /// Only then: someone listening with the tablet face down wants the
  /// screen off, and holding it on would cook the battery for nothing. But
  /// watching the highlight move and having the screen die every thirty
  /// seconds is its own kind of useless.
  /// How long the screen stays on with nobody touching it.
  ///
  /// Watching the highlight is the reason to hold the screen awake, and
  /// nobody watches for an hour: an audiobook gets put down and listened
  /// to. Held forever it is the largest single drain on the phone —
  /// bigger than synthesising the speech — and it was reported as the
  /// phone running hot and dying fast. So it is a lease, not a grant.
  static const _awakeFor = Duration(minutes: 3);

  Timer? _awakeLease;

  void _keepScreenOn() {
    final eligible = _narrator.state == NarratorState.playing &&
        !_grimoire &&
        widget.settings.wordFollow &&
        widget.settings.followReading;
    _setAwake(eligible && _watching);
  }

  /// True until the lease runs out; a touch takes it back.
  bool _watching = true;

  /// ONLY a touch and the moment the screen is claimed may renew this.
  ///
  /// It must NOT be renewed from [_keepScreenOn], which runs on every
  /// narrator tick — several times a sentence. Renewing there pushes the
  /// deadline back for as long as the book is being read, which is exactly
  /// the forever-on behaviour this exists to end. (Written that way first;
  /// the test noticed.)
  void _renewAwakeLease() {
    _awakeLease?.cancel();
    _awakeLease = Timer(_awakeFor, () {
      // The reading carries on — only the screen gives up. It is still a
      // book being read aloud, which is the point of the app.
      _watching = false;
      _setAwake(false);
    });
  }

  /// A touch means somebody is looking. Cheap enough to call per gesture.
  void _stillWatching() {
    _watching = true;
    if (_awake) {
      _renewAwakeLease();
    } else {
      _keepScreenOn();      // takes it back, which starts a fresh lease
    }
  }

  void _setAwake(bool want) {
    if (want == _awake) return;
    _awake = want;
    want ? _renewAwakeLease() : _awakeLease?.cancel();
    try {
      want ? WakelockPlus.enable() : WakelockPlus.disable();
    } catch (_) {
      // not every device has one; the reading is unaffected
    }
  }

  int _describedAt = -1;

  /// Keep the notification saying where in the book the reading has got to.
  void _describeForTheLockScreen() {
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    final at = _narrator.index;
    if (at == _describedAt) return;
    _describedAt = at;
    final percent = ((at + 1) / d.sentences.length * 100).clamp(0, 100).round();
    NowPlaying.position = '$percent% through';
  }

  /// Swap the system voice for the reader's chosen one, if they have chosen
  /// one and it is downloaded. Failing that, the system voice stays — a
  /// missing voice must never mean a book that will not read aloud.
  Future<void> _adoptChosenVoice() async {
    final key = widget.settings.voice;
    if (key.isEmpty) return;
    // The Kokoro model is three hundred megabytes and takes the better part
    // of a minute to load. Until this finishes the reader is on the system
    // voice, and saying nothing about it reads as "it picked the wrong
    // voice" rather than "it is not ready yet".
    if (mounted) setState(() => _voiceLoading = true);
    try {
      final engine = await buildPiperEngine(widget.library.root, key,
          speaker: widget.settings.voiceSpeaker);
      if (engine == null || !mounted) return;
      await _narrator.swapEngine(engine);
      await _narrator.configure(rate: widget.settings.speed);
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('chosen voice unavailable, staying on the system one: $e');
    } finally {
      if (mounted) setState(() => _voiceLoading = false);
    }
  }

  /// Take on whatever was chosen in the voice screen.
  ///
  /// Two different changes arrive here and they cost very different
  /// things. A different VOICE is a different model: seventy-five
  /// megabytes off the disk, so it is only done when the voice really
  /// changed. A different NARRATOR is the SAME model read by someone
  /// else — an argument to each run — so it costs nothing and must not
  /// trigger a reload.
  ///
  /// Getting this wrong is why choosing another narrator did nothing:
  /// only the voice key was re-applied on the way back, the key had not
  /// changed, and so the book carried on in the first narrator no matter
  /// which one was picked.
  Future<void> _applyVoiceChoice() async {
    final engine = _narrator.engine;
    final piper = engine is PiperTts ? engine : null;
    switch (voiceSwitchFor(
      wantKey: widget.settings.voice,
      wantSpeaker: widget.settings.voiceSpeaker,
      liveKey: piper?.voice.key,
      liveSpeaker: piper?.speaker ?? -1,
      liveIsKokoro: engine is KokoroTts,
    )) {
      case VoiceSwitch.narrator:
        piper!.narrator = widget.settings.voiceSpeaker;
        await _narrator.configure(rate: widget.settings.speed);
      case VoiceSwitch.reload:
        await _adoptChosenVoice();
      case VoiceSwitch.none:
        await _narrator.configure(rate: widget.settings.speed);
    }
  }

  /// True while the chosen voice is still being loaded off disk.
  bool _voiceLoading = false;

  /// Slider positions while a finger is down, before they are committed.
  double? _sizeDrag;
  double? _spacingDrag;

  void _finished() {
    _saveNow();
    if (_announcedFinish || !mounted) return;
    _announcedFinish = true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('Finished'),
      backgroundColor: t.panel,
    ));
  }

  /// Saving the whole index re-encodes every book, bookmark and highlight,
  /// so it is debounced rather than run on every sentence and every tap.
  final _flush = _Debounce(const Duration(milliseconds: 900));

  void _saveSoon() => _flush.run(_saveNow);

  void _saveNow() {
    // a settings change made seconds before the app is backgrounded is
    // still sitting behind its own debounce
    widget.settings.flush();
    final d = _doc;
    if (d == null || d.sentences.isEmpty) return;
    // "last read" means read, not opened — it is what orders the shelves
    widget.book.lastReadTs = DateTime.now().millisecondsSinceEpoch / 1000.0;
    widget.library.maybeAutocomplete(widget.book);
    widget.library.save();
  }

  /// Read the book again after something changed its length.
  ///
  /// Turning the publisher's matter off removes about half a dozen sentences
  /// from the front, so every index after it moves. The pagination cache is
  /// keyed by book and layout, not by content, and would otherwise hand back
  /// pages measured against text that is no longer there.
  Future<void> _reopenBook() async {
    _measured.clear();
    await _narrator.stop();
    setState(() {
      _doc = null;
      _pages = null;
      _run = null;
    });
    await _load();
  }

  /// The pictures of this book, or none. Never throws: a book that cannot
  /// show its pictures is still a book.
  Future<List<BookPicture>> _findPictures(Document doc) async {
    _shelf?.close();
    _shelf = null;
    if (widget.book.ext != '.epub') return const [];
    try {
      final path = widget.library.bookPath(widget.book);
      final found = await _picturesFor(path, doc.display);
      if (found.isEmpty) return const [];
      _shelf = PictureShelf.open(path);
      return found;
    } catch (_) {
      return const [];
    }
  }

  /// The place in the text the picture should match.
  ///
  /// The sentence being read, when it is on the page in front of the
  /// reader; otherwise the page itself, so leafing through shows each
  /// page's own picture.
  int _pictureSpot(Document doc) {
    int? spoken;
    if (doc.sentences.isNotEmpty) {
      final s = doc.sentences[
          _narrator.index.clamp(0, doc.sentences.length - 1)];
      spoken = s.end - 1;
    }
    final pages = _pages;
    if (!_grimoire || pages == null) return spoken ?? 0;
    final (a, b) = pages.rangeFor(_page, doc.display.length);
    if (spoken != null && spoken >= a && spoken < b) return spoken;
    // the first picture printed on this page, or else the one before it
    final onPage = pictureAt(_pictures, b - 1);
    if (onPage < 0 || _pictures[onPage].offset < a) return a;
    var first = onPage;
    while (first > 0 && _pictures[first - 1].offset >= a) {
      first--;
    }
    return _pictures[first].offset;
  }

  /// The reading, with the book's current picture beside it.
  ///
  /// The picture has a fixed share of the screen rather than sitting in the
  /// text: every page then has the same room for words, so nothing about
  /// measuring the book or keeping a place in it changes.
  Widget _withPicture(Document doc, Widget body) {
    final shelf = _shelf;
    if (_pictures.isEmpty || shelf == null) return body;
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth > c.maxHeight;
      final at = pictureAt(_pictures, _pictureSpot(doc));
      final bytes = shelf.bytes(_pictures[at < 0 ? 0 : at].name);
      final pane = GestureDetector(
        key: const ValueKey('book-picture'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _stillWatching(),
        // Beside the text the picture sits on the screen's left edge, and
        // the left edge has always meant "back a page". It still does.
        onTapUp: (d) {
          if (wide && _grimoire && d.localPosition.dx < c.maxWidth * 0.16) {
            _turn(-1);
          } else if (bytes != null) {
            _showPicture(bytes);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: bytes == null
              ? const SizedBox.expand()
              : Center(
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    // keep the old picture up until the new one is decoded
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
        ),
      );
      // The text is the first child and the picture is laid out before it:
      // the picture is a companion to the page, and everything that looks
      // for "the page" should go on finding the page.
      return Flex(
        direction: wide ? Axis.horizontal : Axis.vertical,
        textDirection: TextDirection.rtl,
        verticalDirection: VerticalDirection.up,
        children: [
          Expanded(child: body),
          SizedBox(
            width: wide ? c.maxWidth * 0.5 : c.maxWidth,
            height: wide ? c.maxHeight : c.maxHeight * 0.45,
            child: pane,
          ),
        ],
      );
    });
  }

  /// The picture on its own, to pinch and look at closely.
  void _showPicture(Uint8List bytes) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: SafeArea(
            child: InteractiveViewer(
              maxScale: 5,
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> _load() async {
    try {
      final doc = await bookLoader(widget.library.bookPath(widget.book),
          trim: widget.settings.trimBoilerplate,
          dropPublisher: widget.settings.trimPublisher);
      if (!mounted) return;

      // If the book has been re-shaped since it was last read — the
      // publisher's matter trimmed out, say — the saved index counted
      // against text that is no longer there. The words survive it, so
      // find them and go where they went. Before the document is published,
      // because the first pagination reads the resume position.
      if (widget.library.reanchor(widget.book, doc)) {
        unawaited(widget.library.save());
      }

      // A fresh book skips Gutenberg's boilerplate, as the desktop does.
      // This has to happen BEFORE the document is published: the first
      // pagination reads the resume position, and only the first one does.
      if (widget.book.position == 0 &&
          widget.book.furthest == 0 &&
          widget.settings.skipFrontMatter) {
        final begin = contentStartSentence(doc);
        if (begin > 0) widget.book.position = begin;
      }

      // The pictures come BEFORE the document is published too. They take
      // part of the screen, so a book that gained them a moment after its
      // first page was measured would be measured twice.
      final pictures = await _findPictures(doc);
      if (!mounted) return;

      setState(() {
        _doc = doc;
        _pictures = pictures;
      });
      widget.book.total = doc.sentences.length;
      widget.book.lastReadTs =
          DateTime.now().millisecondsSinceEpoch / 1000.0;
      await widget.library.save();

      await _narrator.attach(doc);
      await _narrator.configure(
          voice: widget.settings.voice, rate: widget.settings.speed);
      // start where the reader left off, as the desktop does
      _narrator.index =
          widget.book.position.clamp(0, doc.sentences.length - 1);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// One typeface chip, set IN that typeface with a word about it.
  ///
  /// Showing the name in the face itself is the only honest preview: the
  /// reader can see what they are choosing before the whole book changes.
  Widget _fontChip(String name,
      {required bool chosen, required VoidCallback onPick}) {
    final note = readingFontNotes[name] ?? '';
    return ChoiceChip(
      label: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name,
              style: TextStyle(
                fontFamily: resolveReadingFont(name),
                fontSize: 15,
                color: chosen ? t.accentFg : t.fg,
              )),
          if (note.isNotEmpty)
            Text(note,
                style: TextStyle(
                  fontSize: 10,
                  color: chosen ? t.accentFg : t.fgDim,
                )),
        ],
      ),
      selected: chosen,
      selectedColor: t.accent,
      backgroundColor: t.btnBg,
      onSelected: (_) => onPick(),
    );
  }

  TextStyle get _textStyle => TextStyle(
        // resolved, not taken at its word — the setting may name a face
        // written by the desktop that this device has never heard of
        fontFamily: resolveReadingFont(widget.settings.font),
        fontSize: widget.settings.fontSize,
        height: widget.settings.lineSpacing,
        color: t.fg,
      );

  /// Character offset the reader should resume at.
  ///
  /// The saved spot, NOT the furthest marker. The desktop takes the later of
  /// the two, but it can afford to: there, the marker only moves when a
  /// sentence is actually read. Here a page turn moves it too, so taking the
  /// later of the two would drag a deliberate re-read of an earlier chapter
  /// back to the high-water mark every time the book was reopened.
  int get _resumeOffset {
    final doc = _doc;
    if (doc == null || doc.sentences.isEmpty) return 0;
    final idx = widget.book.position
        .clamp(0, doc.sentences.length - 1);
    return doc.sentences[idx].start;
  }

  /// Pagination in progress, or null when there is none.
  PaginationRun? _run;

  /// The character offset the reader should land on once enough of the book
  /// has been measured to know which page that is.
  /// The character offset the reader is actually on — the one thing that
  /// survives a re-measure. Null only before the first place is known.
  /// Written by every deliberate move (via _persist) and by _jumpToOffset;
  /// re-pagination only ever READS it.
  int? _placeAt;
  bool _placing = false;

  /// Start or continue measuring the book for this page size.
  ///
  /// A real book took half a second to lay out on a desktop and several
  /// times that on a tablet, and this runs on the UI thread inside
  /// LayoutBuilder — so it happened on every open, every change of typeface
  /// or size, and every rotation, as a freeze. Text layout cannot be moved
  /// off the UI thread (dart:ui's text engine only exists there), so it is
  /// done in frame-sized slices instead.
  void _ensurePages(Size box) {
    final doc = _doc;
    if (doc == null) return;
    final sig = layoutSignature(
        textLength: doc.display.length, page: box, style: _textStyle);
    if (_run != null && _run!.signature == sig) return; // already at it
    if (_run == null && _pages != null && _pages!.signature == sig) return;

    // Keep the reader on the same words when the layout changes — using
    // the place we were TOLD to be, never one re-derived from the
    // pagination being thrown away. That derivation was the rotation bug,
    // twice over:
    //
    //   * rangeFor() rounds an offset DOWN to a page break and pageOf()
    //     rounds down again, so portrait -> landscape -> portrait landed on
    //     a page at or BEFORE the one you left, drifting backwards a page
    //     at a time every time the tablet was turned;
    //   * worse, line 533 replaces _pages with the new run's PARTIAL result
    //     while _page still holds the old orientation's number, so a second
    //     layout pass inside that window read rangeFor() off the measuring
    //     frontier and threw the reader several pages into the book.
    //
    // _placeAt is now authoritative: _persist() sets it on every deliberate
    // move, and re-measuring only ever consumes it.
    _placeAt ??= _resumeOffset;
    _placing = true;

    // measured this book at this size before — reopening is instant
    final key = '${widget.book.id}|$sig';
    final known = _measured[key];
    if (known != null) {
      _run = null;
      _pages = known;
      _page = known.pageOf(_placeAt!);
      _placing = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }

    final run = PaginationRun(
      text: doc.display,
      style: _textStyle,
      page: box,
      // measure the styled tree, so headings are accounted for
      spans: (a, b) => _measureSpan(doc, a, b),
    );
    // one slice now, so the first frame has something rather than nothing —
    // and a short book finishes here, with no pumping at all
    final finished = run.step(
        budget: sliceMeasuring ? const Duration(milliseconds: 8) : null);
    _pages = run.result;
    _run = finished ? null : run;
    _settle(run);
    if (!finished) {
      _pump();
      return;
    }
    _remember(key, _pages!);
    // This runs during LAYOUT (inside LayoutBuilder), but the bottom bar was
    // already built for this frame and would show a stale — on the first
    // frame, empty — page count. Ask for one more frame now that the pages
    // exist, or the readout never catches up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// Land on the page the reader was on, as soon as it is known.
  ///
  /// Safe to do before the rest of the book is measured: breaks are found
  /// forward from the start, so once the page containing an offset exists
  /// no later work can move it.
  void _settle(PaginationRun run) {
    if (!_placing) return;
    if (!run.reaches(_placeAt!) && !run.done) return;
    _page = _pages!.pageOf(_placeAt!);
    _placing = false;
  }

  /// Keep measuring, a frame at a time, until the book is done.
  void _pump() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final run = _run;
      if (!mounted || run == null) return;
      final finished = run.step();
      _pages = run.result;
      _settle(run);
      if (finished) {
        _run = null;
        _remember('${widget.book.id}|${run.signature}', _pages!);
      }
      setState(() {});
      if (!finished) _pump();
    });
  }

  /// Where the slider's thumb is while a finger is on it. Null the rest of
  /// the time, so the slider follows the page rather than the other way
  /// round.
  double? _scrubbing;

  /// Coarse movement through the book.
  ///
  /// Without one the only way from page 12 to page 400 is four hundred
  /// taps. Scrubbing is LOOKING, not reading — it must not drag the
  /// furthest-read marker along behind it and file an unread book as done.
  /// The slider's row is always this tall, whether or not there is a slider
  /// in it.
  ///
  /// Its height is part of the page's height, which is part of the layout
  /// signature. Letting it come and go re-measured the book, which hid the
  /// slider, which re-measured the book: on the tablet the page count went
  /// up to 246 and then started again from nothing, for ever.
  static const double _sliderRow = 26;

  Widget _pageSlider() {
    final pages = _pages;
    // no slider until the count has stopped moving — one whose end keeps
    // running away is worse than none — but the space stays
    if (_run != null) return const SizedBox(height: _sliderRow);
    if (pages == null || pages.pageCount < 3) {
      return const SizedBox(height: _sliderRow);
    }
    final last = (pages.pageCount - 1).toDouble();
    return SizedBox(
      height: _sliderRow,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2,
          activeTrackColor: t.accent,
          inactiveTrackColor: t.line,
          thumbColor: t.accent,
          overlayColor: t.accent.withValues(alpha: 0.12),
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        ),
        child: Slider(
          value: (_scrubbing ?? _page.toDouble()).clamp(0, last),
          max: last,
          onChanged: (v) => setState(() => _scrubbing = v),
          onChangeEnd: (v) {
            final to = v.round().clamp(0, pages.pageCount - 1);
            setState(() {
              _turnDir = to > _page ? 1 : -1;
              _page = to;
              _scrubbing = null;
            });
            _persist(advanceProgress: false);
          },
        ),
      ),
    );
  }

  void _turn(int delta) {
    final pages = _pages;
    if (pages == null) return;
    final next = (_page + delta).clamp(0, pages.pageCount - 1);
    if (next == _page) return;
    setState(() {
      _turnDir = delta.sign;
      _page = next;
    });
    _persist();
  }

  /// Record where the reader is.
  ///
  /// [advanceProgress] separates reading from looking. Turning a page is
  /// reading and moves the progress marker; jumping to a chapter, a search
  /// hit or a note is looking, and must not — otherwise a tap on the last
  /// chapter marks an unread book 100% read and files it on Completed.
  void _persist({bool advanceProgress = true}) {
    final doc = _doc;
    final pages = _pages;
    if (doc == null || pages == null || doc.sentences.isEmpty) return;
    final (start, _) = pages.rangeFor(_page, doc.display.length);
    // This is the reading place, exactly: the first character on the page
    // the reader is looking at. Kept alongside the sentence index because
    // sentenceAt() below rounds to the sentence CONTAINING that offset,
    // which usually began on the previous page — fine for "where am I in
    // the book", one page wrong for "put me back where I was".
    _placeAt = start;
    // first sentence beginning on this page becomes "where I am"
    final idx = doc.sentenceAt(start);
    // and what is on this page is what might be tapped next
    _narrator.primeFrom(idx);
    widget.book.position = idx;
    // remember the WORDS as well as the number, so this place can be found
    // again if the book is ever re-shaped underneath it
    widget.book.anchor = Library.anchorFor(doc, idx);
    if (advanceProgress && idx > widget.book.furthest) {
      widget.book.furthest = idx;
    }
    _saveSoon();
  }

  @override
  Widget build(BuildContext context) {
    if (_error.isNotEmpty) {
      return Scaffold(
        backgroundColor: t.bg,
        appBar: AppBar(backgroundColor: t.bg, foregroundColor: t.fg),
        body: Center(
            child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Could not open this book.\n\n$_error',
              style: TextStyle(color: t.fgDim)),
        )),
      );
    }
    final doc = _doc;
    if (doc == null) {
      return Scaffold(
        backgroundColor: t.bg,
        body: Center(
            child: CircularProgressIndicator(color: t.accent, strokeWidth: 2)),
      );
    }

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _withPicture(
                        doc, _grimoire ? _pagedBody(doc) : _mimicBody(doc)),
                  ),
                  // The search strip FLOATS over the reading. In the bar it
                  // was part of the page's height, so starting a search
                  // re-measured the whole book — the same fault the bar
                  // itself had, in a second place.
                  if (_query.trim().length >= 2)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _searchBar(doc),
                    ),
                ],
              ),
            ),
            // The bar STAYS in the layout whether it is shown or not.
            // Taking it out changed the page's height, which changed the
            // layout signature, which threw away the pagination and put
            // "Finding your place" over the page — seconds of blank screen
            // for a tap that should cost nothing. The slider row was given
            // a fixed height for exactly this reason; the bar itself was
            // left free to do it anyway.
            IgnorePointer(
              ignoring: !_chrome,
              child: AnimatedOpacity(
                opacity: _chrome ? 1 : 0,
                duration: const Duration(milliseconds: 140),
                child: _bar(doc),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // The room it is given, not the screen: beside a picture that is half.
  Widget _mimicBody(Document doc) => LayoutBuilder(
      builder: (context, c) => Center(
        child: SizedBox(
          width: _columnWidth(c.maxWidth),
          child: MimicView(
            doc: doc,
            narrator: _narrator,
            theme: t,
            style: _textStyle,
            follow: widget.settings.followReading,
            wordFollow: widget.settings.wordFollow,
            // tapping a line means READ THIS ONE — it used to only move
            // the marker unless the book was already being read
            onTapSentence: _narrator.readFrom,
            highlights: widget.library.highlightsFor(widget.book.id),
            // the bookmark, drawn in Mimic exactly as the page draws it
            mark: _markedSentence(doc),
            onLongPressOffset: (at) => _showWordActions(doc, at),
          ),
        ),
      ));

  double _columnWidth(double available) =>
      (available - pageInset(widget.settings.margin) * 2)
          .clamp(200.0, maxLineWidth);

  /// Shown only while the reader's own page is still being found.
  Widget _measuring() {
    final run = _run;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 120,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: run?.fraction,
                minHeight: 3,
                backgroundColor: t.line,
                color: t.accent,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Finding your place',
              style: TextStyle(color: t.fgDim, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _pagedBody(Document doc) {
    return LayoutBuilder(builder: (context, c) {
                // the reading column: the margin setting as a real inset,
                // capped so a tablet does not get a 900 px line
                final inset = pageInset(widget.settings.margin);
                final width =
                    (c.maxWidth - inset * 2).clamp(200.0, maxLineWidth);
                final box = Size(width - 4, c.maxHeight - 24);
                _ensurePages(box);
                // Still working out which page the reader is on. Only
                // happens when resuming a long way into a book that has
                // just been re-measured, and it is seconds at most — but
                // the app stays awake through it rather than freezing.
                if (_placing) return _measuring();
                final pages = _pages!;
                final (a, b) = pages.rangeFor(_page, doc.display.length);

                return GestureDetector(
                  // any touch means somebody is looking at it
                  onTapDown: (_) => _stillWatching(),
                  behavior: HitTestBehavior.opaque,
                  // Long-press picks a word; dragging from there selects a
                  // run of text. Highlighting a whole sentence at a time was
                  // the only thing on offer, and a quotation is rarely a
                  // whole sentence.
                  onLongPressStart: (d) {
                    final at = _offsetUnder(
                        doc, d.localPosition, c, width, a, b);
                    setState(() {
                      _selFrom = at;
                      _selTo = at;
                      _dragged = false;
                    });
                  },
                  onLongPressMoveUpdate: (d) {
                    final at = _offsetUnder(
                        doc, d.localPosition, c, width, a, b);
                    if (at == _selTo) return;
                    setState(() {
                      _selTo = at;
                      _dragged = true;
                    });
                  },
                  onLongPressEnd: (d) {
                    final sel = _selection;
                    final from = _selFrom;
                    setState(() {
                      _selFrom = null;
                      _selTo = null;
                      _dragged = false;
                    });
                    if (sel != null) {
                      _selectionActions(doc, sel.$1, sel.$2);
                    } else if (from != null) {
                      _showWordActions(doc, from);
                    }
                  },
                  onLongPressCancel: () => setState(() {
                    _selFrom = null;
                    _selTo = null;
                    _dragged = false;
                  }),
                  // swipe to turn: the idiom every e-reader has, and the
                  // only one that works one-handed
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (v.abs() < 220) return; // a flick, not a drag
                    _turn(v < 0 ? 1 : -1);
                  },
                  // A tap is always the page now. Marking used to live on a
                  // mode behind a pen button, which meant a tap did one of
                  // two different things depending on state you had to
                  // remember; the long press above does it in one gesture.
                  onTapUp: (d) {
                    final x = d.localPosition.dx / c.maxWidth;
                    if (x < 0.28) {
                      _turn(-1);
                    } else if (x > 0.72) {
                      _turn(1);
                    } else {
                      setState(() => _chrome = !_chrome);
                    }
                  },
                  child: Center(
                    child: SizedBox(
                      width: width,
                      child: ClipRect(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(2, 12, 2, 12),
                          child: Align(
                            alignment: Alignment.topLeft,
                            // measured against the SAME tree pagination
                            // used — the reader's own highlights change
                            // colour, never how many lines a page takes
                            child: _turning(_pageText(doc, a, b,
                                maxLines: _pageMaxLines(
                                    _measureSpan(doc, a, b), box))),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
    });
  }

  /// The page WITHOUT the reader's own highlights: what pagination and
  /// hit-testing measure.
  ///
  /// Highlights only add a background colour, but they also split a run of
  /// text into separate spans, and separately-shaped runs do not lay out
  /// quite identically. Measured with highlights, a tap resolved to a
  /// different sentence after the first mark was made — so marking one
  /// sentence moved where the next tap landed. Measuring the unmarked tree
  /// keeps taps stable however much of the page is highlighted.
  TextSpan _measureSpan(Document doc, int a, int b) => TextSpan(
        children: styledSpans(doc.display, a, b, _textStyle, t, doc),
        style: _textStyle,
      );

  /// The page as painted, highlights and all.
  /// Where a drag-selection started and where the finger is now, as offsets
  /// into the document. Null when nothing is being selected.
  int? _selFrom;
  int? _selTo;

  /// True once the finger has actually moved. A long-press that does not
  /// drag keeps the old behaviour — the sentence under it.
  bool _dragged = false;

  (int, int)? get _selection {
    final a = _selFrom, b = _selTo;
    if (a == null || b == null || !_dragged) return null;
    final lo = a < b ? a : b;
    final hi = a < b ? b : a;
    return lo == hi ? null : (lo, hi);
  }

  TextSpan _pageSpan(Document doc, int a, int b) {
    final marks = widget.library.highlightsFor(widget.book.id);
    final extra = <TintedRange>[
      // Search matches. They were counted and listed but never shown on the
      // page, so finding the word you searched for meant reading the page
      // again looking for it.
      for (var i = 0; i < _hits.length; i++)
        if (_hits[i].offset < b && _hits[i].offset + _query.length > a)
          TintedRange(
            _hits[i].offset,
            _hits[i].offset + _query.length,
            i == _hit ? t.accent : t.markBg,
            i == _hit ? t.accentFg : t.markFg,
          ),
      // How far the book has been read. The desktop shows this; the phone
      // kept the number and never drew it, so there was no way to see where
      // you had got to after skipping ahead to look at something.
      if (_furthestMark(doc) case final r?) r,
      // The live selection, drawn through the same painter so a selection
      // over an existing mark cannot draw a character twice.
      if (_selection != null)
        TintedRange(
            _selection!.$1, _selection!.$2, t.userHlBg, t.userHlFg),
    ];
    return TextSpan(
      children: highlightedSpans(
        display: doc.display,
        start: a,
        end: b,
        highlights: marks,
        style: _textStyle,
        theme: t,
        doc: doc,
        extra: extra,
      ),
      style: _textStyle,
    );
  }

  Widget _pageText(Document doc, int a, int b, {int? maxLines}) => Text.rich(
        _pageSpan(doc, a, b),
        key: ValueKey(a),
        style: _textStyle,
        maxLines: maxLines,
        // A dropped line is not a lost line: it opens the next page. Half a
        // line of sliced-off glyph tops is just wrong.
        overflow: TextOverflow.clip,
      );

  /// How many lines the page may paint, or null for "all of them".
  ///
  /// The clamp below exists for ONE case: while a long book is still being
  /// measured, the breaks being painted are provisional, so a page can
  /// arrive holding a line more than the box can show and the box cuts it
  /// through the middle. Trimming it there is safe precisely because that
  /// page is going to be re-measured.
  ///
  /// It is NOT safe once the pagination is settled. The next page starts at
  /// the break, not at whatever the clamp happened to trim to — so any line
  /// trimmed off a settled page is on no page at all. That is the reported
  /// bug: at size 23 on the tablet, page 186 of Queen of Shadows was given
  /// "...all hell broke loose. As it would tomorrow, with Aedion." and
  /// painted only as far as "loose.", and the sentence after it appeared
  /// nowhere — page 187 began after it.
  ///
  /// So: clamp only while measuring. Settled, the break is authoritative
  /// and the page paints everything it was given. If the box really is too
  /// small for it, the last line is clipped — visible, and recoverable by
  /// turning back. Silently dropping a sentence is neither.
  int? _pageMaxLines(TextSpan span, Size box) {
    if (_run == null) return null;
    return _linesThatFit(span, box.width, box.height);
  }

  /// One colour in the Aa panel: a name, then swatches to pick from.
  ///
  /// The first swatch is "whatever the theme says" rather than a colour, so
  /// there is always a way back — a reader who pins a highlight and then
  /// changes theme should not be stuck with a colour chosen for the old one.
  ///
  /// Swatches rather than a colour wheel: these sit behind or under text,
  /// and most of a wheel is unreadable there. The ink on a chosen colour is
  /// worked out from it (see inkFor), so picking a highlight cannot leave
  /// unreadable text on top of it.
  Widget _colourRow(String label, List<int> swatches, int? chosen,
      void Function(int?) pick) {
    Widget dot(int? argb) {
      final selected = chosen == argb;
      return GestureDetector(
        onTap: () => pick(argb),
        child: Container(
          width: 32,
          height: 32,
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: argb == null ? t.btnBg : Color(argb),
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? t.accent : t.line,
              width: selected ? 3 : 1,
            ),
          ),
          child: argb == null
              ? Icon(Icons.block, size: 15, color: t.fgDim)
              : null,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child:
                Text(label, style: TextStyle(color: t.fgDim, fontSize: 12)),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [dot(null), for (final c in swatches) dot(c)],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// How many whole lines of [span] fit in [limit] at [width].
  int _linesThatFit(TextSpan span, double width, double limit) {
    final tp = TextPainter(text: span, textDirection: TextDirection.ltr)
      ..layout(maxWidth: width);
    var filled = 0.0;
    var lines = 0;
    for (final line in tp.computeLineMetrics()) {
      if (filled + line.height > limit) break;
      filled += line.height;
      lines++;
    }
    // a single line taller than the whole page still has to show
    return lines < 1 ? 1 : lines;
  }

  /// The page-turn: the new page slides in from the side you turned towards.
  /// Off by choice in the Aa panel, and the page simply swaps.
  Widget _turning(Widget page) {
    if (!widget.settings.pageAnim) return page;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [...previous, if (current != null) current],
      ),
      transitionBuilder: (child, anim) {
        final incoming = child.key == page.key;
        // forward: the new page comes from the right, the old leaves left
        final from = incoming ? _turnDir.toDouble() : -_turnDir.toDouble();
        return FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
                    begin: Offset(from, 0), end: Offset.zero)
                .animate(anim),
            child: child,
          ),
        );
      },
      child: page,
    );
  }

  /// Character offset under a gesture on the page. The gesture arrives in the
  /// full-width box; the text sits in a centred, padded column.
  int _offsetUnder(Document doc, Offset local, BoxConstraints c, double width,
      int pageStart, int pageEnd) {
    final inset = (c.maxWidth - width) / 2 + 2;
    return offsetAtTap(
      local: Offset(local.dx - inset, local.dy - 12),
      span: _measureSpan(doc, pageStart, pageEnd),
      start: pageStart,
      maxWidth: width - 4,
    );
  }

  /// The mark already on this sentence, if there is one.
  ///
  /// Matched by SENTENCE, not by raw offset. A long press in the blank line
  /// between paragraphs resolves to an offset outside every sentence, so an
  /// offset test finds no existing mark and would lay a second one over the
  /// first.
  Highlight? _markOn(Document doc, int index) {
    final s = doc.sentences[index.clamp(0, doc.sentences.length - 1)];
    for (final h in widget.library.highlightsFor(widget.book.id)) {
      if (h.start < s.end && h.end > s.start) return h;
    }
    return null;
  }

  /// What you can do with a run of text you have just dragged across.
  ///
  /// The ends are pushed out to whole words: nobody means to quote half of
  /// "acquaintance", and a finger cannot be trusted to land on a letter
  /// boundary anyway.
  void _selectionActions(Document doc, int from, int to) {
    final (start, end) = snapToWords(doc.display, from, to);
    if (end <= start) return;
    final text = doc.display.substring(start, end).trim();
    if (text.isEmpty) return;
    final oneWord = Dictionary.cleanWord(text);
    final looksLikeAWord = !text.contains(RegExp(r'\s'));

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${end - start} characters selected',
                  style: TextStyle(color: t.fgDim, fontSize: 11)),
              const SizedBox(height: 6),
              Text(
                text,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: t.fg,
                    fontFamily: chromeFont,
                    fontStyle: FontStyle.italic,
                    fontSize: 14),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (looksLikeAWord && oneWord.isNotEmpty)
                    _action(Icons.menu_book, 'Define',
                        () => _define(oneWord)),
                  _action(Icons.edit, 'Highlight',
                      () => _markRange(doc, start, end)),
                  _action(Icons.sticky_note_2_outlined, 'Note', () {
                    final h = _markRange(doc, start, end);
                    if (h != null) _editNote(h);
                  }),
                  _action(Icons.copy, 'Copy', () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: const Text('Copied'),
                      duration: const Duration(seconds: 1),
                      backgroundColor: t.panel,
                    ));
                  }),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Mark exactly [start, end), rather than the sentence around it.
  Highlight? _markRange(Document doc, int start, int end) {
    if (end <= start) return null;
    final preview = doc.display.substring(start, end).trim();
    widget.library.addHighlight(widget.book.id, start, end, preview);
    widget.library.save();
    setState(() {});
    return widget.library.highlightsFor(widget.book.id).firstWhere(
        (h) => h.start == start && h.end == end,
        orElse: () =>
            Highlight(start: start, end: end, preview: preview, ts: 0));
  }

  void _showWordActions(Document doc, int offset) {
    final word =
        Dictionary.cleanWord(wordAtOffset(doc.display, offset));
    final sentence = doc.sentenceAt(offset);
    // Marking a sentence that is already marked would lay a second
    // highlight over the first, so the action becomes its opposite.
    final marked = _markOn(doc, sentence);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (word.isNotEmpty)
                Text(word,
                    style: TextStyle(
                        color: t.head,
                        fontFamily: chromeFont,
                        fontSize: 20,
                        fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              // the sentence the finger landed on, so Copy and Note say
              // what they will act on
              Text(
                _sentenceText(doc, sentence),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: t.fgDim,
                    fontFamily: chromeFont,
                    fontStyle: FontStyle.italic,
                    fontSize: 13),
              ),
              const SizedBox(height: 12),
              // The three you came here for. These were two buttons in the
              // bar — a pen and a bookmark — each carried permanently for a
              // gesture used once a chapter. A long press is where a reader
              // already reaches to act on a particular sentence.
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (marked == null)
                    _action(Icons.edit, 'Highlight',
                        () => _markSentence(doc, sentence))
                  else
                    _action(Icons.edit_off, 'Unhighlight', () {
                      widget.library.highlights[widget.book.id]
                          ?.removeWhere((x) => identical(x, marked));
                      widget.library.save();
                      setState(() {});
                    }),
                  // a note used to cost two gestures: mark, then tap again
                  _action(Icons.sticky_note_2_outlined, 'Note', () {
                    final h = marked ?? _markSentence(doc, sentence);
                    if (h != null) _editNote(h);
                  }),
                  _action(Icons.bookmark_border, 'Bookmark',
                      () => _bookmarkAt(doc, sentence)),
                ],
              ),
              const SizedBox(height: 10),
              Divider(color: t.line, height: 1),
              const SizedBox(height: 10),
              // Quieter, but not gone: looking a word up and getting a
              // quote out of a book are both things this reader can do.
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  // Reading aloud belongs to Mimic. Offering it on a page in
                  // Grimoire is what let the book start talking in the mode
                  // that has no way to stop it.
                  if (!_grimoire)
                    _action(Icons.play_arrow, 'Read from here',
                        () => _narrator.readFrom(sentence)),
                  if (word.isNotEmpty)
                    _action(Icons.menu_book, 'Define', () => _define(word)),
                  _action(Icons.copy, 'Copy', () async {
                    await Clipboard.setData(
                        ClipboardData(text: _sentenceText(doc, sentence)));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: const Text('Copied'),
                      duration: const Duration(seconds: 1),
                      backgroundColor: t.panel,
                    ));
                  }),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The desktop's Define popup: look it up, show it where you are.
  void _define(String word) {
    final dict = widget.dictionary ?? Dictionary(widget.library.root);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(word,
                  style: TextStyle(
                      color: t.head,
                      fontFamily: chromeFont,
                      fontSize: 20,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              FutureBuilder<String>(
                future: dict.define(word),
                builder: (_, snap) => Text(
                  snap.data ?? 'Looking up…',
                  style: TextStyle(
                      color: snap.hasData ? t.fg : t.fgDim,
                      fontSize: 14,
                      height: 1.45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) =>
      ElevatedButton.icon(
        onPressed: () {
          Navigator.of(context).pop();
          onTap();
        },
        icon: Icon(icon, size: 17),
        label: Text(label),
        style: ElevatedButton.styleFrom(
            backgroundColor: t.btnBg, foregroundColor: t.fg),
      );

  String _sentenceText(Document doc, int index) {
    if (doc.sentences.isEmpty) return '';
    return doc.sentences[index.clamp(0, doc.sentences.length - 1)].text;
  }

  /// Highlight a whole sentence, or open the note if it is already marked.
  /// Returns the highlight, so a caller can go straight on to its note.
  Highlight? _markSentence(Document doc, int index) {
    if (doc.sentences.isEmpty) return null;
    final s = doc.sentences[index.clamp(0, doc.sentences.length - 1)];
    final already = widget.library
        .highlightsFor(widget.book.id)
        .where((h) => h.start < s.end && h.end > s.start)
        .toList();
    if (already.isNotEmpty) {
      return already.first;
    }
    widget.library.addHighlight(widget.book.id, s.start, s.end, s.text);
    widget.library.save();
    setState(() {});
    return widget.library
        .highlightsFor(widget.book.id)
        .firstWhere((h) => h.start == s.start && h.end == s.end,
            orElse: () => Highlight(
                start: s.start, end: s.end, preview: s.text, ts: 0));
  }

  void _editNote(Highlight h) {
    final controller = TextEditingController(text: h.note);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('“${h.preview}”',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: t.fgDim,
                        fontFamily: chromeFont,
                        fontStyle: FontStyle.italic)),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  maxLines: 4,
                  autofocus: true,
                  style: TextStyle(color: t.fg),
                  decoration: InputDecoration(
                    hintText: 'Note',
                    hintStyle: TextStyle(color: t.fgDim),
                    filled: true,
                    fillColor: t.card,
                    border: OutlineInputBorder(
                        borderSide: BorderSide(color: t.line)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ElevatedButton(
                      onPressed: () {
                        h.note = controller.text.trim();
                        widget.library.save();
                        Navigator.of(context).pop();
                        setState(() {});
                      },
                      style: ElevatedButton.styleFrom(
                          backgroundColor: t.accent,
                          foregroundColor: t.accentFg),
                      child: const Text('Save'),
                    ),
                    const SizedBox(width: 10),
                    TextButton(
                      onPressed: () {
                        widget.library
                            .highlightsFor(widget.book.id)
                            .removeWhere((x) => identical(x, h));
                        widget.library.save();
                        Navigator.of(context).pop();
                        setState(() {});
                      },
                      child: Text('Remove highlight',
                          style: TextStyle(color: t.fg)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar(Document doc) {
    return Container(
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_grimoire) _pageSlider(),
          SizedBox(
            height: 54,
            // Three zones. What sits in the middle is the whole difference
            // between the modes: Mimic is a player and gets the transport,
            // Grimoire is a book and gets the readout — which is how the
            // desktop has always drawn it.
            //
            // The transport used to be in both, because Grimoire had no way
            // to stop a reading that had been started from the long-press
            // sheet. That is fixed at the source now: Grimoire cannot start
            // one, and changing to it pauses whatever was already going.
            child: Row(
              children: [
                // left: leaving, and finding your way about
                _barButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.chevron_left, color: t.fg),
                  tooltip: 'Library',
                ),
                _barButton(
                  onPressed: () => _openChapters(doc),
                  icon: Icon(Icons.menu, color: t.fg, size: 20),
                  tooltip: 'Contents, notes and search',
                ),
                Expanded(
                  child: _grimoire
                      // A long "3%  ·  page 128 of 1043  ·  6 pages left in
                      // chapter" would otherwise push the buttons about, and
                      // the bar's height is part of the page's height.
                      ? Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _pageReadout(doc),
                          ),
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Following the reading belongs with the
                            // transport — it is about the reading, not
                            // about the book — and the desktop has always
                            // drawn it there, immediately left of the
                            // skip-back. There is no reading to follow on
                            // a page, so like the rest of the transport it
                            // is simply absent in Grimoire.
                            _barButton(
                              onPressed: () => widget.settings.update(
                                  (s) => s.followReading = !s.followReading),
                              icon: Icon(Icons.format_align_left,
                                  size: 19,
                                  color: widget.settings.followReading
                                      ? t.accent
                                      : t.fgDim),
                              tooltip: 'Follow the reading',
                            ),
                            const SizedBox(width: 14),
                            _barButton(
                              onPressed: () => _narrator.skip(-1),
                              icon: Icon(Icons.skip_previous,
                                  color: t.fg, size: 22),
                              tooltip: 'Previous sentence',
                            ),
                            _barButton(
                              onPressed: _narrator.toggle,
                              icon: Icon(
                                  _narrator.state == NarratorState.playing
                                      ? Icons.pause
                                      : Icons.play_arrow,
                                  color: t.accent,
                                  size: 30),
                              tooltip:
                                  _narrator.state == NarratorState.playing
                                      ? 'Pause'
                                      : 'Read aloud',
                            ),
                            _barButton(
                              onPressed: () => _narrator.skip(1),
                              icon: Icon(Icons.skip_next,
                                  color: t.fg, size: 22),
                              tooltip: 'Next sentence',
                            ),
                          ],
                        ),
                ),

                // right: how it reads, how it sounds, and which it is.
                // The same three the desktop carries, in the same order —
                // text, then audio, then the mode furthest out.
                //
                // A bookmark button used to sit here. Marking a place is a
                // press-and-hold on the sentence you mean, in both apps;
                // the button was a permanent fixture for one gesture.
                _barButton(
                  onPressed: _showTextOptions,
                  icon: Text('Aa',
                      style: TextStyle(
                          color: t.fg, fontWeight: FontWeight.bold)),
                  tooltip: 'Text options',
                ),
                if (_voiceLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 13),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  _barButton(
                    onPressed: _showAudioOptions,
                    icon: Icon(Icons.volume_up, color: t.fg, size: 21),
                    tooltip: 'Voice and speed',
                  ),
                _barButton(
                  onPressed: _toggleMode,
                  // drawn, not a stock icon: Material has no chest, and the
                  // nearest thing to one is a cardboard carton
                  icon: ModeGlyph(
                      chest: !_grimoire,
                      color: t.fg,
                      accent: t.accent,
                      size: 19),
                  tooltip: _grimoire ? 'Grimoire' : 'Mimic',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _barButton({
    // Nullable: a control that is not available right now stays in its
    // place, greyed, rather than vanishing and shuffling everything else
    // under the reader's thumb.
    required VoidCallback? onPressed,
    required Widget icon,
    required String tooltip,
    VoidCallback? onLongPress,
  }) {
    final button = IconButton(
      onPressed: onPressed,
      icon: icon,
      tooltip: onLongPress == null ? tooltip : null,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
    );
    if (onLongPress == null) return button;
    // A held button shows Flutter's tooltip bubble and nothing else, which
    // is precisely the gesture wanted here — so the tooltip goes and a
    // Semantics label carries the name instead.
    return Semantics(
      label: tooltip,
      button: true,
      child: GestureDetector(onLongPress: onLongPress, child: button),
    );
  }

  /// Page and percent, plus how much of this chapter is left — the desktop's
  /// readout.
  Widget _pageReadout(Document doc) {
    final pages = _pages;
    if (pages == null) return const SizedBox.shrink();
    // Still counting. Saying "page 12 of 40" while the total is climbing
    // would be a lie that corrects itself; the ellipsis is the truth.
    if (_run != null) {
      return Text(
        'page ${_page + 1} of ${pages.pageCount}…   ·   still measuring',
        style: TextStyle(color: t.fgDim, fontSize: 11),
      );
    }
    final pct = pages.pageCount < 2
        ? 0
        : (_page / (pages.pageCount - 1) * 100).round();
    final left = _pagesLeftInChapter(doc, pages);
    final tail = left == null
        ? ''
        : '   ·   ${left.$1} left in ${left.$2 ? 'chapter' : 'book'}';
    return Text(
      '$pct%   ·   page ${_page + 1} of ${pages.pageCount}$tail',
      style: TextStyle(color: t.fgDim, fontSize: 11),
    );
  }

  /// Pages between here and the next heading, phrased as the desktop does.
  /// Null when there is nothing useful to say.
  (String, bool)? _pagesLeftInChapter(Document doc, Pagination pages) {
    if (doc.sentences.isEmpty) return null;
    final here = _currentSentence;
    for (var i = here + 1; i < doc.sentences.length; i++) {
      if (!doc.sentences[i].isHeading) continue;
      final n = pages.pageOf(doc.sentences[i].start) - _page;
      // a heading that lands on THIS page belongs to the chapter we are
      // already in; keep looking rather than dropping the readout entirely
      if (n <= 0) continue;
      return (n == 1 ? '1 page' : '$n pages', true);
    }
    // no heading ahead: what remains is the rest of the book, and calling
    // that "left in chapter" would be a lie
    final n = pages.pageCount - 1 - _page;
    if (n <= 0) return null;
    return (n == 1 ? '1 page' : '$n pages', false);
  }

  /// Have we wandered off from the furthest the book has been read?
  ///
  /// Only then is there anywhere to go back TO. Showing it while you are
  /// already there is a button that does nothing.
  bool _awayFromFurthest(Document doc) {
    final at = widget.book.furthest;
    if (at <= 0 || at >= doc.sentences.length) return false;
    return (_currentSentence - at).abs() > 1;
  }


  int get _currentSentence {
    final doc = _doc;
    if (doc == null || doc.sentences.isEmpty) return 0;
    if (!_grimoire) return _narrator.index;
    final pages = _pages;
    if (pages == null) return widget.book.position;
    final (start, _) = pages.rangeFor(_page, doc.display.length);
    return doc.sentenceAt(start);
  }

  void _openChapters(Document doc, {int tab = 0}) {
    showChaptersSheet(
      context,
      initialTab: tab,
      doc: doc,
      theme: t,
      // The bar button that used to offer this is gone, and the marker on
      // the page is a tint rather than something you can press. Without
      // this there would be no way back to the furthest you had read.
      onBackToFurthest:
          _awayFromFurthest(doc) ? () => _goToFurthest(doc) : null,
      currentSentence: _currentSentence,
      onJump: _jumpToSentence,
      highlights: widget.library.highlightsFor(widget.book.id),
      bookmarks: widget.library.marksFor(widget.book.id),
      onDeleteHighlight: (h) {
        widget.library.highlights[widget.book.id]
            ?.removeWhere((x) => identical(x, h));
        widget.library.save();
        setState(() {});
      },
      onDeleteBookmark: (b) {
        widget.library.bookmarks[widget.book.id]
            ?.removeWhere((x) => identical(x, b));
        widget.library.save();
        setState(() {});
      },
      initialQuery: _query,
      onQueryChanged: (q) => setState(() => _setSearch(doc, q)),
      onJumpToOffset: (at) {
        // land on the hit that was tapped, so stepping carries on from
        // there rather than from the top of the list
        final i = _hits.indexWhere((h) => h.offset == at);
        if (i >= 0) _hit = i;
        _jumpToOffset(doc, at);
      },
    );
  }

  /// The sentence the reading has got furthest through, tinted so it can
  /// be seen on the page.
  ///
  /// Not shown at the very start of a book, where it would mark the first
  /// line of every book anyone had opened, and not when you are already
  /// looking at it.
  /// The sentence the bookmark sits on, or null when there is not one to
  /// show. Shared by both modes so they cannot disagree about where it is.
  int? _markedSentence(Document doc) {
    final at = widget.book.furthest;
    if (at <= 0 || doc.sentences.isEmpty || at >= doc.sentences.length) {
      return null;
    }
    return at;
  }

  TintedRange? _furthestMark(Document doc) {
    final at = widget.book.furthest;
    if (at <= 0 || doc.sentences.isEmpty) return null;
    if (at >= doc.sentences.length) return null;
    final s = doc.sentences[at];
    return TintedRange(s.start, s.end, t.markBg, t.markFg);
  }

  /// Everything about how the book SOUNDS: which voice, how fast.
  ///
  /// The desktop has carried these in the reader all along, behind the
  /// button at the right of its bar; the phone kept them in the Library,
  /// two screens away from the reading they change. Volume is not here
  /// because the phone has a volume rocker.
  void _showAudioOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Audio', style: TextStyle(color: t.head, fontSize: 16)),
                const SizedBox(height: 6),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading:
                      Icon(Icons.record_voice_over, color: t.fg, size: 20),
                  title: Text('Reading voice',
                      style: TextStyle(color: t.fg, fontSize: textBody)),
                  subtitle: Text(
                      widget.settings.voice.isEmpty
                          ? 'The system voice'
                          : widget.settings.voice,
                      style:
                          TextStyle(color: t.fgDim, fontSize: textCaption)),
                  trailing:
                      Icon(Icons.chevron_right, color: t.fgDim, size: 20),
                  onTap: () async {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    final catalogue = await loadVoiceCatalogue();
                    if (!mounted) return;
                    await navigator.push(MaterialPageRoute(
                      builder: (_) => VoiceScreen(
                        settings: widget.settings,
                        catalogue: catalogue,
                        store: VoiceStore(widget.library.root),
                      ),
                    ));
                    if (!mounted) return;
                    // the voice — or the narrator reading it — may have
                    // changed under the reading
                    await _applyVoiceChoice();
                    if (mounted) setState(() {});
                  },
                ),
                const Divider(height: 18),
                Row(
                  children: [
                    Text('Speed', style: TextStyle(color: t.fgDim)),
                    Expanded(
                      child: Slider(
                        value: widget.settings.speed.clamp(0.5, 2.0),
                        min: 0.5,
                        max: 2.0,
                        divisions: 15,
                        activeColor: t.accent,
                        onChanged: (v) {
                          widget.settings.update((s) => s.speed = v);
                          setSheet(() {});
                          setState(() {});
                        },
                        onChangeEnd: (v) =>
                            _narrator.configure(rate: v),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                          '${widget.settings.speed.toStringAsFixed(2)}×',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                              color: t.fg, fontSize: textCaption)),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeThumbColor: t.accent,
                  value: widget.settings.wordFollow,
                  onChanged: (v) {
                    widget.settings.update((s) => s.wordFollow = v);
                    setSheet(() {});
                    setState(() {});
                  },
                  title: Text('Follow word by word',
                      style: TextStyle(color: t.fg, fontSize: textBody)),
                  subtitle: Text(
                      'Light each word as it is spoken, not just the '
                      'sentence',
                      style:
                          TextStyle(color: t.fgDim, fontSize: textCaption)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }





  /// Jump to the furthest the book has been read.
  void _goToFurthest(Document doc) {
    final at = widget.book.furthest;
    if (at <= 0 || at >= doc.sentences.length) return;
    _jumpToSentence(at);
  }

  /// The last thing searched for, kept so reopening the sheet after tapping
  /// a hit does not make the reader type it again.
  String _query = '';

  /// Every match, and which one is being looked at.
  ///
  /// The sheet found these and listed them, then threw them away when it
  /// closed: the page showed no sign of what you had searched for, and
  /// getting to the next one meant opening the sheet and finding your place
  /// in a list of four hundred.
  List<SearchHit> _hits = const [];
  int _hit = 0;

  void _setSearch(Document doc, String q) {
    _query = q;
    _hits = q.trim().length >= 2 ? searchDocument(doc, q) : const [];
    _hit = 0;
  }

  /// Move to the next match, wrapping round at the end.
  void _stepHit(Document doc, int by) {
    if (_hits.isEmpty) return;
    setState(() => _hit = (_hit + by) % _hits.length);
    if (_hit < 0) _hit += _hits.length;
    _jumpToOffset(doc, _hits[_hit].offset);
  }

  void _clearSearch() => setState(() {
        _query = '';
        _hits = const [];
        _hit = 0;
      });

  /// The strip that appears under the reading while a search is live.
  Widget _searchBar(Document doc) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(
        color: t.panel,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(children: [
        Expanded(
          child: Text(
            _hits.isEmpty
                ? 'No matches for “$_query”'
                : '${_hit + 1} of ${_hits.length} for “$_query”',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: t.fgDim, fontSize: 12),
          ),
        ),
        IconButton(
          onPressed: _hits.isEmpty ? null : () => _stepHit(doc, -1),
          icon: Icon(Icons.keyboard_arrow_up, color: t.fg, size: 20),
          tooltip: 'Previous match',
        ),
        IconButton(
          onPressed: _hits.isEmpty ? null : () => _stepHit(doc, 1),
          icon: Icon(Icons.keyboard_arrow_down, color: t.fg, size: 20),
          tooltip: 'Next match',
        ),
        IconButton(
          onPressed: _clearSearch,
          icon: Icon(Icons.close, color: t.fgDim, size: 18),
          tooltip: 'Done',
        ),
      ]),
    );
  }

  /// Go to a character offset — a search hit is a place in the text.
  void _jumpToOffset(Document doc, int offset) {
    if (_grimoire) {
      final pages = _pages;
      if (pages == null) return;
      // The book may still be being measured. pageOf() clamps to what it
      // knows, so a bookmark deep in the book landed at the measuring
      // frontier — and then _persist wrote THAT down as the saved place,
      // losing the real one. Wait for the frontier to reach it instead.
      final run = _run;
      if (run != null && !run.reaches(offset)) {
        setState(() {
          _placeAt = offset;
          _placing = true;
        });
        return;
      }
      setState(() => _page = pages.pageOf(offset));
      _persist(advanceProgress: false);
    } else {
      _jumpToSentence(doc.sentenceAt(offset));
    }
  }

  /// Move the reader to a sentence, in whichever mode is showing.
  void _jumpToSentence(int index) {
    final doc = _doc;
    if (doc == null || doc.sentences.isEmpty) return;
    final i = index.clamp(0, doc.sentences.length - 1);
    if (_grimoire) {
      final pages = _pages;
      if (pages != null) {
        setState(() => _page = pages.pageOf(doc.sentences[i].start));
        _persist(advanceProgress: false); // looking, not reading
      }
    } else {
      _narrator.jumpTo(i);
      widget.book.position = i;
      _saveSoon();
    }
  }

  void _toggleMode() {
    widget.settings.update(
        (s) => s.readerMode = s.isGrimoire ? 'mimic' : 'grimoire');
    // Grimoire is a book. Books do not talk.
    //
    // Leaving Mimic mid-sentence used to carry the reading over into the
    // page, which then had no transport to stop it with — the voice kept
    // going under a silent-looking book.
    //
    // Stop rather than pause. A pause HOLDS the line inside the platform
    // player and leaves the media session standing, so the lock screen or a
    // headset button could start the book talking again over a page. Stop
    // releases both. The place is kept either way: stopping leaves the
    // narrator's sentence where it was, so coming back to Mimic resumes
    // from that line rather than from the middle of it.
    if (_grimoire) unawaited(_narrator.stop());
    // carry the reader's place across the mode change
    final doc = _doc;
    if (doc == null || doc.sentences.isEmpty) return;
    if (_grimoire) {
      final pages = _pages;
      if (pages != null) {
        setState(() =>
            _page = pages.pageOf(doc.sentences[_narrator.index].start));
      }
    } else {
      _narrator.index = widget.book.position
          .clamp(0, doc.sentences.length - 1);
    }
    setState(() {});
  }

  /// Bookmark the sentence that was pressed on.
  ///
  /// The bar's button could only ever mark where the reader WAS — the
  /// narrator's sentence, or the top of the page. Pressing on the line you
  /// want is both more exact and one gesture shorter.
  Future<void> _bookmarkAt(Document doc, int index,
      {bool notify = true}) async {
    if (doc.sentences.isEmpty) return;
    final idx = index.clamp(0, doc.sentences.length - 1);
    final s = doc.sentences[idx];
    final book = widget.book;

    // Moving the marker BACK moves your progress back with it — the
    // percentage on the shelf, and whether the book counts as finished.
    // The desktop asks before doing that; so does this.
    if (idx < book.furthest.clamp(0, doc.sentences.length - 1)) {
      final back = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: t.panel,
          title: Text('Move your place back?',
              style: TextStyle(color: t.head)),
          content: Text(
              'This line is earlier than where your bookmark is now. '
              'Move it — and your progress — back to here?',
              style: TextStyle(color: t.fg)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Leave it', style: TextStyle(color: t.fgDim)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text('Move it', style: TextStyle(color: t.accent)),
            ),
          ],
        ),
      );
      if (back != true) return;
    }

    // The bookmark IS the marker: it pins your place in the book, which is
    // what the blue mark on the page is drawn from. It used to only add a
    // line to a list, and the mark on the page never moved — so the one
    // thing bookmarking is for was the one thing it did not do.
    widget.library.addBookmark(
      book.id,
      Bookmark(
        idx: idx,
        preview: s.text.length > 120 ? s.text.substring(0, 120) : s.text,
        ts: DateTime.now().millisecondsSinceEpoch / 1000.0,
      ),
    );
    book.furthest = idx;
    widget.library.maybeAutocomplete(book);
    await widget.library.save();
    if (!mounted) return;
    setState(() {});          // the mark moves to where it was put

    if (!notify) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Bookmarked'),
        duration: const Duration(seconds: 1),
        backgroundColor: t.panel,
      ),
    );
  }

  void _showTextOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.panel,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) {
          void change(void Function(Settings s) f) {
            widget.settings.update(f);
            setSheet(() {});
            setState(() {});
          }

          return SafeArea(
            child: SingleChildScrollView(
              child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Text', style: TextStyle(color: t.head, fontSize: 16)),
                  const SizedBox(height: 10),
                  // Repagination lays out the whole book. Dragging a slider
                  // would do that on every tick — roughly a second each on
                  // a phone — so the drag only moves the knob, and the
                  // change is committed when the finger lifts.
                  Row(children: [
                    Text('Size', style: TextStyle(color: t.fgDim)),
                    Expanded(
                      child: Slider(
                        value: _sizeDrag ?? widget.settings.fontSize,
                        min: 13,
                        max: 34,
                        divisions: 21,
                        activeColor: t.accent,
                        onChanged: (v) => setSheet(() => _sizeDrag = v),
                        onChangeEnd: (v) {
                          change((s) => s.fontSize = v);
                          setSheet(() => _sizeDrag = null);
                        },
                      ),
                    ),
                    Text('${(_sizeDrag ?? widget.settings.fontSize).round()}',
                        style: TextStyle(color: t.fgDim)),
                  ]),
                  Row(children: [
                    Text('Spacing', style: TextStyle(color: t.fgDim)),
                    Expanded(
                      child: Slider(
                        value: _spacingDrag ?? widget.settings.lineSpacing,
                        min: 1.0,
                        max: 2.2,
                        divisions: 12,
                        activeColor: t.accent,
                        onChanged: (v) => setSheet(() => _spacingDrag = v),
                        onChangeEnd: (v) {
                          change((s) => s.lineSpacing = v);
                          setSheet(() => _spacingDrag = null);
                        },
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final m in ['narrow', 'medium', 'wide'])
                        ChoiceChip(
                          label: Text(m),
                          selected: widget.settings.margin == m,
                          selectedColor: t.accent,
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(
                              color: widget.settings.margin == m
                                  ? t.accentFg
                                  : t.fg),
                          onSelected: (_) => change((s) => s.margin = m),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final name in themeOrder)
                        ChoiceChip(
                          label: Text(themes[name]!.label),
                          selected: widget.settings.theme == name,
                          selectedColor: t.accent,
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(
                              color: widget.settings.theme == name
                                  ? t.accentFg
                                  : t.fg),
                          onSelected: (_) => change((s) => s.theme = name),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _colourRow(
                    'Page text',
                    textSwatches,
                    widget.settings.colorText,
                    (v) => change((s) => s.colorText = v),
                  ),
                  _colourRow(
                    'Reading',
                    readingSwatches,
                    widget.settings.colorSpoken,
                    (v) => change((s) => s.colorSpoken = v),
                  ),
                  _colourRow(
                    'Bookmark',
                    readingSwatches,
                    widget.settings.colorMark,
                    (v) => change((s) => s.colorMark = v),
                  ),
                  _colourRow(
                    'Highlight',
                    readingSwatches,
                    widget.settings.colorHighlight,
                    (v) => change((s) => s.colorHighlight = v),
                  ),
                  const SizedBox(height: 12),
                  Text('Typeface',
                      style: TextStyle(color: t.fgDim, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final name in readingFonts)
                        _fontChip(
                          name,
                          chosen:
                              resolveReadingFont(widget.settings.font) ==
                                  resolveReadingFont(name),
                          onPick: () => change((s) => s.font = name),
                        ),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(children: [
                    Text('Reading speed',
                        style: TextStyle(color: t.fgDim)),
                    Expanded(
                      child: Slider(
                        value: widget.settings.speed.clamp(0.5, 2.0),
                        min: 0.5,
                        max: 2.0,
                        divisions: 15,
                        activeColor: t.accent,
                        onChanged: (v) {
                          change((s) => s.speed = v);
                          _narrator.configure(
                              voice: widget.settings.voice, rate: v);
                        },
                      ),
                    ),
                    Text('${widget.settings.speed.toStringAsFixed(2)}×',
                        style: TextStyle(color: t.fgDim, fontSize: 12)),
                  ]),
                  _switch(
                    'Page-turn animation',
                    widget.settings.pageAnim,
                    (v) => change((s) => s.pageAnim = v),
                  ),
                  _switch(
                    'Follow the words while reading',
                    widget.settings.wordFollow,
                    (v) => change((s) => s.wordFollow = v),
                  ),
                  _switch(
                    'Skip Gutenberg front matter',
                    widget.settings.skipFrontMatter,
                    (v) => change((s) => s.skipFrontMatter = v),
                  ),
                  // Changing this changes how long the book is, so the book
                  // has to be read again for the page count, the sentence
                  // indices and what is on screen to agree.
                  _switch(
                    "Leave out the publisher's matter",
                    widget.settings.trimBoilerplate,
                    (v) {
                      change((s) => s.trimBoilerplate = v);
                      _reopenBook();
                    },
                  ),
                  // Separate from the above: the title page can be worth
                  // keeping when the copyright block on it is not.
                  _switch(
                    'Leave out copyright and printer notices',
                    widget.settings.trimPublisher,
                    (v) {
                      change((s) => s.trimPublisher = v);
                      _reopenBook();
                    },
                  ),
                ],
              ),
            ),
            ),
          );
        },
      ),
    );
  }

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: TextStyle(color: t.fg, fontSize: 13)),
        value: value,
        activeThumbColor: t.accent,
        onChanged: onChanged,
      );
}
