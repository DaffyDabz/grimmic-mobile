/// Reader settings — the same keys the desktop keeps in settings.json, so a
/// reader who moves between them sees the same page.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'voice/narrators.dart';

class Settings extends ChangeNotifier {
  Settings(this._file);

  final File _file;

  // narration
  String voice = '';

  /// Which narrator inside a multi-speaker voice. Ignored by voices that
  /// carry only one.
  int voiceSpeaker = 0;

  /// The narrators pinned to the front of the picker.
  ///
  /// libritts_r carries nine hundred and four, which is a haystack rather
  /// than a choice. A handful are shown instead — and WHICH handful is the
  /// reader's business, not a guess baked into the app: the only person
  /// who can tell a good narrator from a bad one is the person listening.
  List<int> narratorPins = List.of(defaultNarratorPins);
  double speed = 1.0;

  // reading
  String theme = 'ink';
  String readerMode = 'grimoire'; // 'mimic' | 'grimoire'
  String font = 'Georgia';
  double fontSize = 19;
  double lineSpacing = 1.3;
  String margin = 'medium'; // narrow | medium | wide

  /// Colours the reader has pinned, as ARGB ints. Null means "whatever the
  /// theme says" — so changing theme still moves everything untouched, and
  /// only what was deliberately chosen stays put. See GrimmicTheme.copyWith.
  int? colorText;
  int? colorSpoken; // the sentence being read aloud
  int? colorMark; // the how-far-you-have-read marker
  int? colorHighlight; // your own highlights
  bool followReading = true;
  bool wordFollow = true;
  bool pageAnim = true;
  bool skipFrontMatter = true;

  /// Open the last book straight away instead of the Library.
  ///
  /// The same key the desktop keeps, so a reader who uses both gets the
  /// same answer on each.
  bool resumeOnLaunch = false;

  /// Cut the publisher's matter off both ends of a book: the catalogue entry
  /// with the release date and the gutenberg.org link, and the licence that
  /// follows the last line. On by default — nobody chose to read it, and
  /// Mimic reads it aloud.
  bool trimBoilerplate = true;

  /// The printer's and publisher's notices on a title page: the copyright
  /// line, the reservation of rights, where it was set and printed. A third
  /// of the catalogue opens on a block of it. Separate from the above
  /// because a reader might want the title page and not the legal matter.
  bool trimPublisher = true;

  /// Manga turns right-to-left: the far page of a spread comes first, and
  /// a tap on the LEFT edge is "next". Western comics go the other way,
  /// so this is a setting rather than a rule.
  bool mangaRtl = true;

  /// Show two comic pages at once when the screen is wide enough.
  ///
  /// A picture book is drawn across the fold: one image runs over both open
  /// pages. One page at a time cuts every drawing in half.
  bool mangaSpread = false;

  static Future<Settings> load(Directory root) async {
    final s = Settings(File(p.join(root.path, 'settings.json')));
    try {
      final j = jsonDecode(s._file.readAsStringSync()) as Map<String, dynamic>;
      s.voice = (j['voice'] ?? s.voice) as String;
      s.voiceSpeaker = ((j['voice_speaker'] ?? s.voiceSpeaker) as num).toInt();
      final pins = j['narrator_pins'];
      if (pins is List && pins.isNotEmpty) {
        s.narratorPins = [
          for (final n in pins)
            if (n is num) n.toInt(),
        ];
      }
      s.speed = ((j['speed'] ?? s.speed) as num).toDouble();
      s.theme = (j['theme'] ?? s.theme) as String;
      s.readerMode = (j['reader_mode'] ?? s.readerMode) as String;
      s.font = (j['grimoire_font'] ?? s.font) as String;
      // The desktop's ranges are not the phone's. A value outside the
      // slider's own range makes Slider assert and the Aa panel crash, so
      // anything read from a shared settings.json is clamped on the way in.
      s.fontSize =
          ((j['grimoire_size'] ?? s.fontSize) as num).toDouble().clamp(13, 34);
      s.lineSpacing = ((j['grimoire_spacing'] ?? s.lineSpacing) as num)
          .toDouble()
          .clamp(1.0, 2.2);
      s.speed = s.speed.clamp(0.5, 2.0);
      s.margin = (j['grimoire_margin'] ?? s.margin) as String;
      int? asColor(Object? v) => v is num ? v.toInt() : null;
      s.colorText = asColor(j['color_text']);
      s.colorSpoken = asColor(j['color_spoken']);
      s.colorMark = asColor(j['color_mark']);
      s.colorHighlight = asColor(j['color_highlight']);
      s.followReading = (j['follow_reading'] ?? s.followReading) as bool;
      s.wordFollow = (j['word_follow'] ?? s.wordFollow) as bool;
      s.pageAnim = (j['page_anim'] ?? s.pageAnim) as bool;
      s.skipFrontMatter =
          (j['skip_frontmatter'] ?? s.skipFrontMatter) as bool;
      s.resumeOnLaunch =
          (j['resume_on_launch'] ?? s.resumeOnLaunch) as bool;
      s.mangaRtl = (j['manga_rtl'] ?? s.mangaRtl) as bool;
      s.mangaSpread = (j['manga_spread'] ?? s.mangaSpread) as bool;
      s.trimBoilerplate =
          (j['trim_boilerplate'] ?? s.trimBoilerplate) as bool;
      s.trimPublisher =
          (j['trim_publisher'] ?? s.trimPublisher) as bool;
    } catch (_) {
      // no settings yet, or unreadable — defaults are fine
    }
    return s;
  }

  Future<void> save() async {
    try {
      // Written beside and renamed, the way the library index is. Settings
      // are saved on every slider drag, so a kill mid-write is not a rare
      // event, and a truncated file reads as "no settings yet" — the theme,
      // the typography and the chosen voice all silently back to defaults.
      final tmp = File('${_file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode({
        // `voice` is deliberately not written. Nothing on the phone sets it,
        // so writing the empty default back would wipe the desktop's chosen
        // voice out of a shared settings.json on the first slider drag.
        if (voice.isNotEmpty) 'voice': voice,
        if (voiceSpeaker > 0) 'voice_speaker': voiceSpeaker,
        'narrator_pins': narratorPins,
        'speed': speed,
        'theme': theme,
        'reader_mode': readerMode,
        'grimoire_font': font,
        'grimoire_size': fontSize,
        'grimoire_spacing': lineSpacing,
        'grimoire_margin': margin,
        'follow_reading': followReading,
        'word_follow': wordFollow,
        'page_anim': pageAnim,
        'skip_frontmatter': skipFrontMatter,
        'resume_on_launch': resumeOnLaunch,
        'manga_rtl': mangaRtl,
        'manga_spread': mangaSpread,
        'trim_boilerplate': trimBoilerplate,
        'trim_publisher': trimPublisher,
        'color_text': colorText,
        'color_spoken': colorSpoken,
        'color_mark': colorMark,
        'color_highlight': colorHighlight,
      }), flush: true);
      tmp.renameSync(_file.path);
    } catch (_) {
      // a failed settings write must never break reading
    }
  }

  Timer? _saveTimer;

  void update(void Function(Settings s) change) {
    change(this);
    notifyListeners();
    // Dragging a slider fires this on every tick. Writing the file each
    // time is a synchronous disk write per frame; collapse the burst.
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), save);
  }

  /// Write now — for when the app is going away and the timer will not fire.
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await save();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }

  bool get isGrimoire => readerMode == 'grimoire';
}
