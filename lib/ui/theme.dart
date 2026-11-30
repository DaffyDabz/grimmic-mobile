/// The desktop's palettes, ported from reader/theme.py.
/// Every colour in the app comes through [GrimmicTheme] so switching theme
/// retints everything, exactly like the desktop.
library;

import 'package:flutter/material.dart';

import '../core/settings.dart';

class GrimmicTheme {
  const GrimmicTheme({
    required this.name,
    required this.label,
    required this.bg,
    required this.panel,
    required this.card,
    required this.fg,
    required this.fgDim,
    required this.head,
    required this.accent,
    required this.accentActive,
    required this.accentFg,
    required this.btnBg,
    required this.btnActive,
    required this.hlBg,
    required this.hlFg,
    required this.markBg,
    required this.markFg,
    required this.userHlBg,
    required this.userHlFg,
    required this.line,
  });

  final String name;
  final String label;
  final Color bg, panel, card;
  final Color fg, fgDim, head;
  final Color accent, accentActive, accentFg;
  final Color btnBg, btnActive;
  final Color hlBg, hlFg; // the sentence being read
  final Color markBg, markFg; // progress marker
  final Color userHlBg, userHlFg; // your own highlights
  final Color line;

  bool get isDark => bg.computeLuminance() < 0.4;

  /// The same theme with individual colours swapped out.
  ///
  /// The four themes are all-or-nothing, so there was no way to change just
  /// the highlight without changing the whole page. Overrides sit ON TOP of
  /// a theme rather than replacing it: anything left null keeps whatever
  /// the theme said, so a theme change still moves everything the reader
  /// has not deliberately pinned.
  GrimmicTheme copyWith({
    Color? fg,
    Color? hlBg,
    Color? hlFg,
    Color? markBg,
    Color? markFg,
    Color? userHlBg,
    Color? userHlFg,
    Color? accent,
  }) =>
      GrimmicTheme(
        name: name,
        label: label,
        bg: bg,
        panel: panel,
        card: card,
        fg: fg ?? this.fg,
        fgDim: fgDim,
        head: head,
        accent: accent ?? this.accent,
        accentActive: accentActive,
        accentFg: accentFg,
        btnBg: btnBg,
        btnActive: btnActive,
        hlBg: hlBg ?? this.hlBg,
        hlFg: hlFg ?? this.hlFg,
        markBg: markBg ?? this.markBg,
        markFg: markFg ?? this.markFg,
        userHlBg: userHlBg ?? this.userHlBg,
        userHlFg: userHlFg ?? this.userHlFg,
        line: line,
      );
}

/// A colour the reader picked, or null for "whatever the theme says".
Color? colorOrNull(int? argb) => argb == null ? null : Color(argb);

/// Readable ink for a chosen background, so a pale highlight never ends up
/// with pale text on it. Picked from the background's own luminance rather
/// than from the theme, because the reader can choose a light highlight in
/// a dark theme and vice versa.
Color inkFor(Color background) =>
    background.computeLuminance() < 0.45 ? const Color(0xFFF4F1EA) : const Color(0xFF15130F);

/// The swatches offered for each colour in the Aa panel.
///
/// A full colour wheel is the wrong tool: these are reading colours, and
/// most of the wheel is unreadable behind text. A short row of usable ones
/// is quicker to pick from and cannot produce something unreadable.
const List<int> readingSwatches = [
  0xFFFFD54F, // amber
  0xFFA5D6A7, // green
  0xFF90CAF9, // blue
  0xFFCE93D8, // violet
  0xFFEF9A9A, // rose
  0xFF80CBC4, // teal
  0xFFFFAB91, // coral
  0xFFE6E0D4, // parchment
];

/// Text colours are a different problem from highlights: they have to carry
/// a whole page, so they are near-neutrals plus a couple of warm inks.
const List<int> textSwatches = [
  0xFFF4F1EA, // paper white
  0xFFE8E2D5, // warm white
  0xFFD9D4C8, // soft grey
  0xFFCFC6B0, // sepia
  0xFF3A3630, // dark ink
  0xFF15130F, // black ink
];

const _midnight = GrimmicTheme(
  name: 'midnight', label: 'Midnight',
  bg: Color(0xFF121212), panel: Color(0xFF191919), card: Color(0xFF222222),
  fg: Color(0xFFECEAE6), fgDim: Color(0xFF9E9C97), head: Color(0xFFFFFFFF),
  accent: Color(0xFFE2A84B), accentActive: Color(0xFFF0BC69),
  accentFg: Color(0xFF241A06),
  btnBg: Color(0xFF2A2A2A), btnActive: Color(0xFF363636),
  hlBg: Color(0xFF443A1C), hlFg: Color(0xFFFFDF8E),
  markBg: Color(0xFF173A45), markFg: Color(0xFFA5E3F5),
  userHlBg: Color(0xFF3D2140), userHlFg: Color(0xFFEEC6F5),
  line: Color(0xFF2C2C2C),
);

const _paper = GrimmicTheme(
  name: 'paper', label: 'Paper',
  bg: Color(0xFFEFE9DD), panel: Color(0xFFF8F4EB), card: Color(0xFFFFFDF6),
  fg: Color(0xFF35302A), fgDim: Color(0xFF6E6455), head: Color(0xFF1F1A12),
  accent: Color(0xFFB06F22), accentActive: Color(0xFF96591A),
  accentFg: Color(0xFF0F0C07),
  btnBg: Color(0xFFE2DBCA), btnActive: Color(0xFFD4CAB4),
  hlBg: Color(0xFFFFE3A0), hlFg: Color(0xFF2F2408),
  markBg: Color(0xFFCFE4BD), markFg: Color(0xFF1E3512),
  userHlBg: Color(0xFFF3D3EE), userHlFg: Color(0xFF4A1440),
  line: Color(0xFFDCD3BF),
);

const _ink = GrimmicTheme(
  name: 'ink', label: 'Ink',
  bg: Color(0xFF000000), panel: Color(0xFF0B0B0B), card: Color(0xFF151515),
  fg: Color(0xFFF2F2F2), fgDim: Color(0xFF8F8F8F), head: Color(0xFFFFFFFF),
  accent: Color(0xFFF0B652), accentActive: Color(0xFFFFCA70),
  accentFg: Color(0xFF241A06),
  btnBg: Color(0xFF1C1C1C), btnActive: Color(0xFF282828),
  hlBg: Color(0xFF3B2E0F), hlFg: Color(0xFFFFE19A),
  markBg: Color(0xFF0F3340), markFg: Color(0xFFA5E6FA),
  userHlBg: Color(0xFF38173D), userHlFg: Color(0xFFEFC4F7),
  line: Color(0xFF1F1F1F),
);

const _nord = GrimmicTheme(
  name: 'nord', label: 'Nord',
  bg: Color(0xFF2E3440), panel: Color(0xFF353C4A), card: Color(0xFF3D4555),
  fg: Color(0xFFE5E9F0), fgDim: Color(0xFFAEB9CD), head: Color(0xFFFFFFFF),
  accent: Color(0xFF88C0D0), accentActive: Color(0xFFA3D3E1),
  accentFg: Color(0xFF12262C),
  btnBg: Color(0xFF434C5E), btnActive: Color(0xFF4F5A70),
  hlBg: Color(0xFF45586F), hlFg: Color(0xFFD9E8FA),
  markBg: Color(0xFF31564F), markFg: Color(0xFFC8F0E2),
  userHlBg: Color(0xFF5B4A63), userHlFg: Color(0xFFEFDCF7),
  line: Color(0xFF3B4252),
);

const Map<String, GrimmicTheme> themes = {
  'midnight': _midnight,
  'paper': _paper,
  'ink': _ink,
  'nord': _nord,
};

const List<String> themeOrder = ['midnight', 'paper', 'ink', 'nord'];
const String defaultTheme = 'midnight';

GrimmicTheme themeByName(String? name) =>
    themes[name] ?? themes[defaultTheme]!;

/// The reader's theme with their own colour choices laid over it.
///
/// Every screen resolves its colours through here, so a pinned highlight
/// looks the same in the paged view, the scrolling reader, the chapter
/// sheet and the shelf. The foreground of a chosen background is derived
/// rather than asked for — nobody wants to pick a highlight colour AND the
/// ink that has to stay readable on it.
GrimmicTheme themeFor(Settings s) {
  final spoken = colorOrNull(s.colorSpoken);
  final mark = colorOrNull(s.colorMark);
  final mine = colorOrNull(s.colorHighlight);
  return themeByName(s.theme).copyWith(
    fg: colorOrNull(s.colorText),
    hlBg: spoken,
    hlFg: spoken == null ? null : inkFor(spoken),
    markBg: mark,
    markFg: mark == null ? null : inkFor(mark),
    userHlBg: mine,
    userHlFg: mine == null ? null : inkFor(mine),
  );
}

/// The reading faces offered in the Aa panel.
///
/// These four SHIP WITH THE APP. The list used to be the desktop's —
/// Palatino, Baskerville, Iowan Old Style, Hoefler Text — which are Apple
/// faces that do not exist on Android, so most of the chips picked a name
/// nothing could resolve and the page did not change. A face you can choose
/// should be a face you get, and the same face on every device.
const List<String> readingFonts = [
  'Crimson',
  'Spectral',
  'PT Serif',
  'Cardo',
  'System',
];

/// The face the app itself is set in — titles, shelves, menus.
///
/// This was 'Georgia' everywhere, which no Android device has, so the whole
/// interface quietly fell back to whatever serif the system felt like. It
/// ships now, so it is a decision rather than an accident.
const String chromeFont = 'Spectral';

/// The face the reader gets by default.
const String defaultReadingFont = 'Crimson';

/// A one-line description under each name, because "Cardo" tells nobody
/// anything about what their book will look like.
const Map<String, String> readingFontNotes = {
  'Crimson': 'old-style, warm',
  'Spectral': 'made for screens',
  'PT Serif': 'sturdy, high contrast',
  'Cardo': 'classical, quiet',
  'System': "this device's own",
};

/// What to actually render [name] with.
///
/// Settings written by the desktop — or by an older build of this app —
/// name faces that are not here. Rather than silently falling back to
/// whatever the system feels like, each is mapped to the closest thing
/// that ships, so an old setting still means something.
String? resolveReadingFont(String? name) {
  if (name == null || name.isEmpty) return defaultReadingFont;
  final face = readingFonts.contains(name)
      ? name
      : (_legacy[name] ?? defaultReadingFont);
  // 'System' means exactly that: no family, let the platform choose. It has
  // to be applied AFTER the mapping as well as before it — 'Helvetica' maps
  // to it, and returning the word itself would ask for a font called
  // "System", which is no font at all.
  return face == 'System' ? null : face;
}

/// Old names, mapped to the nearest face that ships.
const Map<String, String> _legacy = {
  // screen-first serifs with a large x-height
  'Georgia': 'Spectral',
  'Charter': 'Spectral',
  'Cambria': 'Spectral',
  'Constantia': 'Spectral',
  // old-style book faces
  'Garamond': 'Crimson',
  'Palatino': 'Crimson',
  'Baskerville': 'Crimson',
  'Hoefler Text': 'Crimson',
  'Iowan Old Style': 'Crimson',
  'Bookman': 'Crimson',
  // upright, sturdy, high contrast
  'Times New Roman': 'PT Serif',
  'Times': 'PT Serif',
  // there is no bundled sans; the platform has a perfectly good one
  'Helvetica': 'System',
  'Arial': 'System',
};

/// The four sizes the interface is allowed to be.
///
/// There were fourteen, four of them fractional — 10.5, 11.5, 12.5, 13.5.
/// Half-points are the tell that nobody was working from a ramp: they are
/// not decisions, they are nudges. With no ramp nothing has a rank, so a
/// sheet title and a section header at the same size read as peers while
/// two sheet titles at different sizes read as different kinds of thing.
///
/// [body] is deliberately Material's own default, so the text that was
/// never given a size stops being an accident and becomes the same choice.
/// The READING text is not on this scale — that is the reader's own, from
/// thirteen to thirty-four.
const double textCaption = 12;
const double textBody = 14;
const double textSection = 16;
const double textTitle = 20;

/// The distances the interface is allowed to use.
///
/// There were eighteen, so the left edge of the content stepped in and out
/// as you scrolled — the thing that makes an interface feel accumulated
/// rather than drawn. [gutter] is where content starts on every screen.
const double gutter = 16;
const double gapXS = 4;
const double gapS = 8;
const double gapM = 12;
const double gapL = 16;
const double gapXL = 24;

/// The top of a screen, the same on every screen.
///
/// There were three ideas of a header: the Library announced itself at one
/// size, the voice screen at another, and Discover not at all — it put its
/// name in caption grey at the BOTTOM, which is what an unfinished screen
/// looks like. The 48-wide slots on both sides keep the title optically
/// centred whether or not there is a button in either of them.
class GrimmicHeader extends StatelessWidget {
  const GrimmicHeader({
    super.key,
    required this.title,
    required this.theme,
    this.leading,
    this.trailing,
  });

  final String title;
  final GrimmicTheme theme;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 52,
        child: Row(
          children: [
            SizedBox(width: 48, child: leading),
            Expanded(
              child: Center(
                child: Text(title,
                    style: TextStyle(
                      color: theme.fg,
                      fontSize: textTitle,
                      fontWeight: FontWeight.bold,
                    )),
              ),
            ),
            SizedBox(width: 48, child: trailing),
          ],
        ),
      );
}

/// Reading column width for the margin setting, as on the desktop. Kept
/// because the same settings.json is shared with it.
double columnWidth(String margin) => switch (margin) {
      'narrow' => 1180,
      'wide' => 700,
      _ => 940,
    };

/// The widest a line of prose should ever get.
///
/// A 10-inch tablet is wide enough to run a line to about eighty characters,
/// which is past the point where the eye loses its place coming back to the
/// start of the next one. Sixty to seventy-five is the comfortable band.
const double maxLineWidth = 620;

/// How much air to leave down each side of the page, in logical pixels.
///
/// The desktop's setting is a COLUMN WIDTH, which does not translate: its
/// narrowest column is 454 px after scaling, wider than a phone, so every
/// margin setting clamped to the full screen and did nothing. On a phone
/// the meaningful quantity is the inset.
double pageInset(String margin) => switch (margin) {
      'narrow' => 12,
      'wide' => 40,
      _ => 24,
    };

ThemeData materialTheme(GrimmicTheme t) {
  final base = t.isDark ? ThemeData.dark() : ThemeData.light();
  return base.copyWith(
    // The interface font, applied ONCE rather than written out by hand on
    // whichever widget somebody remembered. It was set in twenty-four
    // places out of a hundred and twenty, so a shelf name was Spectral and
    // the book titles directly beneath it were Roboto — two faces an inch
    // apart, which reads as two apps sharing a screen.
    //
    // The reading column is unaffected: it takes its family from the
    // reader's own style, which is the reader's choice, not the chrome's.
    textTheme: base.textTheme.apply(fontFamily: chromeFont),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: chromeFont),
    scaffoldBackgroundColor: t.bg,
    canvasColor: t.bg,
    colorScheme: base.colorScheme.copyWith(
      surface: t.bg,
      primary: t.accent,
      onPrimary: t.accentFg,
      secondary: t.accent,
    ),
    dividerColor: t.line,
    textSelectionTheme: TextSelectionThemeData(
      selectionColor: t.hlBg,
      cursorColor: t.accent,
      selectionHandleColor: t.accent,
    ),
  );
}
