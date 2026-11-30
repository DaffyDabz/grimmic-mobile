/// Mimic mode: the whole book scrolling, the spoken sentence lit, the words
/// tinting as they are said. Tap a sentence to read from there.
///
/// Rendered ONE PARAGRAPH AT A TIME.
///
/// The first version built the entire book as a single `Text.rich` — every
/// sentence of a 700 KB novel as inline spans in one paragraph — and the
/// word-follow sweep rebuilt it fourteen times a second. On a real tablet
/// that blocked the UI thread for twelve seconds and the app appeared to
/// freeze. Tests never caught it because a test document is three sentences
/// long. Only the paragraphs on screen are built now, and only the one
/// being spoken rebuilds as the sweep moves.
library;

import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../core/narrator.dart';
import '../core/store.dart';
import '../core/textproc.dart';
import 'theme.dart';

class MimicView extends StatefulWidget {
  const MimicView({
    super.key,
    required this.doc,
    required this.narrator,
    required this.theme,
    required this.style,
    required this.follow,
    required this.wordFollow,
    required this.onTapSentence,
    this.highlights = const [],
    this.mark,
    this.onLongPressOffset,
  });

  final Document doc;
  final Narrator narrator;
  final GrimmicTheme theme;
  final TextStyle style;
  final bool follow;
  final bool wordFollow;
  final void Function(int sentenceIndex) onTapSentence;

  /// Your own highlights, painted under the text.
  final List<Highlight> highlights;

  /// Where your bookmark is: the sentence the place-marker sits on.
  ///
  /// Grimoire has drawn this all along, through the page painter. Mimic
  /// had no idea it existed, so bookmarking while listening moved a mark
  /// you could not see.
  final int? mark;

  /// Long-press opens the word actions — define or highlight.
  final void Function(int charOffset)? onLongPressOffset;

  @override
  State<MimicView> createState() => _MimicViewState();
}

class _MimicViewState extends State<MimicView> {
  final _controller = ItemScrollController();

  /// Sentence indices grouped by the block (paragraph) they belong to.
  late List<List<int>> _blocks;

  /// Which block each sentence is in, so the reader can be followed.
  late List<int> _blockOfSentence;

  int _lastCentred = -1;

  /// The sentence the reader is on. Held separately from the narrator so
  /// the LIST only rebuilds when the reader moves to a new sentence — a
  /// word-by-word rebuild of every visible paragraph left the highlight
  /// trailing the voice.
  int _sentence = -1;

  @override
  void initState() {
    super.initState();
    _group();
    _sentence = widget.narrator.index;
    widget.narrator.addListener(_onNarrator);
  }

  @override
  void dispose() {
    widget.narrator.removeListener(_onNarrator);
    super.dispose();
  }

  void _onNarrator() {
    if (!mounted) return;
    if (widget.narrator.index != _sentence) {
      setState(() => _sentence = widget.narrator.index);
    }
  }

  @override
  void didUpdateWidget(MimicView old) {
    super.didUpdateWidget(old);
    if (!identical(old.doc, widget.doc)) {
      _group();
      _lastCentred = -1;
    }
  }

  void _group() {
    final sentences = widget.doc.sentences;
    _blocks = [];
    _blockOfSentence = List<int>.filled(sentences.length, 0);
    var current = <int>[];
    var currentBlock = -1;
    for (var i = 0; i < sentences.length; i++) {
      if (sentences[i].block != currentBlock && current.isNotEmpty) {
        _blocks.add(current);
        current = <int>[];
      }
      currentBlock = sentences[i].block;
      _blockOfSentence[i] = _blocks.length;
      current.add(i);
    }
    if (current.isNotEmpty) _blocks.add(current);
    if (_blocks.isEmpty) _blocks.add(const <int>[]);
  }

  /// Keep the sentence being read on screen.
  ///
  /// Runs even when nothing is playing: opening a book you are three hundred
  /// pages into must not show you chapter one, and tapping a chapter while
  /// paused must actually move the page. Only the ANIMATION is conditional.
  void _followCurrent() {
    final idx = widget.narrator.index;
    if (idx == _lastCentred) return;
    final first = _lastCentred < 0;
    if (!widget.follow && !first) return;
    _lastCentred = idx;
    final block = idx >= 0 && idx < _blockOfSentence.length
        ? _blockOfSentence[idx]
        : 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.isAttached) return;
      if (first) {
        _controller.jumpTo(index: block, alignment: 0.3);
      } else {
        _controller.scrollTo(
          index: block,
          alignment: 0.3,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _followCurrent();
    return ScrollablePositionedList.builder(
      itemScrollController: _controller,
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 24),
      itemCount: _blocks.length,
      itemBuilder: (_, i) => _Paragraph(
        sentences: _blocks[i],
        doc: widget.doc,
        narrator: widget.narrator,
        theme: widget.theme,
        style: widget.style,
        wordFollow: widget.wordFollow,
        highlights: widget.highlights,
        // only the paragraph the mark is inside needs it
        mark: (widget.mark != null &&
                widget.mark! >= _blocks[i].first &&
                widget.mark! <= _blocks[i].last)
            ? widget.mark
            : null,
        onTapSentence: widget.onTapSentence,
        onLongPressOffset: widget.onLongPressOffset,
        // only this one watches the word-by-word progress
        speaking: _sentence >= _blocks[i].first &&
            _sentence <= _blocks[i].last,
      ),
    );
  }
}

/// One paragraph. Listens to the narrator itself, so a sweep tick rebuilds
/// only the paragraph being spoken rather than the whole book.
class _Paragraph extends StatelessWidget {
  const _Paragraph({
    required this.sentences,
    required this.doc,
    required this.narrator,
    required this.theme,
    required this.style,
    required this.wordFollow,
    required this.highlights,
    required this.mark,
    required this.onTapSentence,
    required this.onLongPressOffset,
    required this.speaking,
  });

  /// True for the one paragraph the voice is inside. Only that paragraph
  /// listens to the narrator, so a word update repaints one paragraph
  /// rather than every paragraph on screen.
  final bool speaking;

  final List<int> sentences;
  final Document doc;
  final Narrator narrator;
  final GrimmicTheme theme;
  final TextStyle style;
  final bool wordFollow;
  final List<Highlight> highlights;

  /// The bookmarked sentence, when it falls inside this paragraph.
  final int? mark;
  final void Function(int sentenceIndex) onTapSentence;
  final void Function(int charOffset)? onLongPressOffset;

  int get _from => sentences.isEmpty ? 0 : doc.sentences[sentences.first].start;
  int get _to => sentences.isEmpty ? 0 : doc.sentences[sentences.last].end;

  @override
  Widget build(BuildContext context) {
    if (sentences.isEmpty) return const SizedBox.shrink();
    if (!speaking) return _content(context, _span());
    return AnimatedBuilder(
      animation: narrator,
      builder: (context, _) => _content(context, _span()),
    );
  }

  Widget _content(BuildContext context, TextSpan span) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) {
        final at = _offsetAt(context, d.localPosition, span);
        if (at != null) onTapSentence(doc.sentenceAt(at));
      },
      onLongPressStart: onLongPressOffset == null
          ? null
          : (d) {
              final at = _offsetAt(context, d.localPosition, span);
              if (at != null) onLongPressOffset!(at);
            },
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Text.rich(span),
      ),
    );
  }

  TextSpan _span() {
    final display = doc.display;
    final cur = narrator.index;
    final speaking = narrator.state == NarratorState.playing;
    final out = <InlineSpan>[];
    var cursor = _from;

    for (final i in sentences) {
      final s = doc.sentences[i];
      if (s.start > cursor) {
        out.add(TextSpan(text: display.substring(cursor, s.start)));
      }
      final base = s.isHeading
          ? style.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.head,
              fontSize: (style.fontSize ?? 16) * 1.15)
          : style;

      if (i == cur) {
        final spokenTo =
            wordFollow && speaking ? narrator.wordEnd.clamp(s.start, s.end) : s.start;
        final lit = base.copyWith(
            backgroundColor: theme.hlBg, color: theme.hlFg);
        if (spokenTo > s.start) {
          out.add(TextSpan(
              text: display.substring(s.start, spokenTo),
              style: lit.copyWith(color: theme.accent)));
          out.add(TextSpan(
              text: display.substring(spokenTo, s.end), style: lit));
        } else {
          out.add(TextSpan(
              text: display.substring(s.start, s.end), style: lit));
        }
      } else {
        out.addAll(_marked(s.start, s.end, base));
      }
      cursor = s.end;
    }
    if (cursor < _to) {
      out.add(TextSpan(text: display.substring(cursor, _to)));
    }
    return TextSpan(children: out, style: style);
  }

  /// Text for [from, to) with your highlights tinted underneath — and the
  /// bookmark, in the mark colours the paged view uses, so the same place
  /// looks the same in both modes.
  List<InlineSpan> _marked(int from, int to, TextStyle base) {
    final display = doc.display;
    final tints = <(int, int, Color, Color)>[
      for (final h in highlights)
        if (h.end > from && h.start < to)
          (h.start, h.end, theme.userHlBg, theme.userHlFg),
      if (mark != null && mark! < doc.sentences.length)
        if (doc.sentences[mark!].end > from &&
            doc.sentences[mark!].start < to)
          (
            doc.sentences[mark!].start,
            doc.sentences[mark!].end,
            theme.markBg,
            theme.markFg,
          ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (tints.isEmpty) {
      return [TextSpan(text: display.substring(from, to), style: base)];
    }
    final out = <InlineSpan>[];
    var cursor = from;
    for (final (start, end, bg, fg) in tints) {
      final a = start.clamp(from, to);
      final b = end.clamp(from, to);
      // tints may overlap each other; never draw a character twice
      if (b <= cursor) continue;
      if (a > cursor) {
        out.add(TextSpan(text: display.substring(cursor, a), style: base));
        cursor = a;
      }
      out.add(TextSpan(
        text: display.substring(cursor, b),
        style: base.copyWith(backgroundColor: bg, color: fg),
      ));
      cursor = b;
    }
    if (cursor < to) {
      out.add(TextSpan(text: display.substring(cursor, to), style: base));
    }
    return out;
  }

  /// Where in the text did that gesture land?
  ///
  /// Measured against THIS paragraph only. The old version laid out the
  /// whole book to answer a single tap.
  int? _offsetAt(BuildContext context, Offset local, TextSpan span) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final tp = TextPainter(text: span, textDirection: TextDirection.ltr)
      ..layout(maxWidth: box.size.width);
    return _from + tp.getPositionForOffset(local).offset;
  }
}
