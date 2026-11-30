/// Browse the whole catalogue by letter — the desktop's A-Z, on a phone.
library;

import 'package:flutter/material.dart';

import '../core/az_index.dart';
import '../core/catalog.dart';
import '../core/settings.dart';
import '../core/store.dart';
import 'theme.dart';

/// The order the chips sit in: everything that does not begin with a
/// letter first, then the alphabet.
const azLetters = [
  '#',
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
];

class AzScreen extends StatefulWidget {
  const AzScreen({
    super.key,
    required this.settings,
    required this.library,
    required this.onOpen,
  });

  final Settings settings;
  final Library library;

  /// What to do with a book somebody picked — the Discover screen's own
  /// preview-and-download, so this screen never learns how to fetch.
  final Future<void> Function(CatalogEntry) onOpen;

  @override
  State<AzScreen> createState() => _AzScreenState();
}

class _AzScreenState extends State<AzScreen> {
  GrimmicTheme get t => themeFor(widget.settings);

  Map<String, int> _counts = const {};
  String _letter = 'A';
  List<CatalogEntry>? _books;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final counts = await AzIndex.letters();
    if (!mounted) return;
    setState(() => _counts = counts);
    await _show(_counts.containsKey('A') ? 'A' : (_counts.keys.firstOrNull ?? 'A'));
  }

  Future<void> _show(String letter) async {
    setState(() {
      _letter = letter;
      _loading = true;
    });
    final books = await AzIndex.books(letter);
    if (!mounted) return;
    setState(() {
      _books = books;
      _loading = false;
    });
  }

  /// Books already on the shelf are not offered again.
  bool _owned(CatalogEntry e) => widget.library.books.any((b) =>
      b.source == 'gutenberg:${e.gid}' ||
      b.title.toLowerCase() == e.title.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final shown =
        (_books ?? const <CatalogEntry>[]).where((e) => !_owned(e)).toList();
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: [
            GrimmicHeader(
              title: 'A–Z',
              theme: t,
              leading: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.chevron_left, color: t.fg),
                tooltip: 'Back',
              ),
            ),
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final l in azLetters)
                    if (_counts.containsKey(l))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: ChoiceChip(
                          label: Text(l),
                          selected: _letter == l,
                          selectedColor: t.accent,
                          backgroundColor: t.btnBg,
                          labelStyle: TextStyle(
                              color: _letter == l ? t.accentFg : t.fg),
                          onSelected: (_) => _show(l),
                        ),
                      ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, gapXS, gutter, gapXS),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _loading
                      ? 'Opening $_letter…'
                      : '${shown.length} under $_letter',
                  style: TextStyle(color: t.fgDim, fontSize: textCaption),
                ),
              ),
            ),
            Expanded(
              // No spinner: a letter comes off the app's own assets in
              // milliseconds, and the line above already says which one is
              // opening. A spinner here would be a wheel that turns once.
              child: _loading
                  ? const SizedBox.shrink()
                  : shown.isEmpty
                      ? Center(
                          child: Text(
                              _counts.isEmpty
                                  ? 'The A–Z index is not in this build.'
                                  : 'Nothing left under $_letter — you have '
                                      'them all.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: t.fgDim)),
                        )
                      : ListView.builder(
                          // fifty-five thousand books, built a screen at a
                          // time: the list only ever holds what is visible
                          itemCount: shown.length,
                          itemBuilder: (_, i) => _line(shown[i]),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  /// A line, not a cover.
  ///
  /// Five thousand covers under S would be five thousand downloads from
  /// gutenberg.org — which is both slow and rude. The alphabet is for
  /// finding a title you already have in mind; the picture can wait until
  /// the preview.
  Widget _line(CatalogEntry e) => ListTile(
        dense: true,
        title: Text(e.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: t.fg, fontSize: textBody)),
        subtitle: e.author.isEmpty
            ? null
            : Text(e.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: t.fgDim, fontSize: textCaption)),
        trailing: Icon(Icons.chevron_right, color: t.fgDim, size: 18),
        onTap: () => widget.onOpen(e),
      );
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
