/// Choosing the reading voice.
///
/// Every voice Piper publishes is offered — a hundred and seventy-odd,
/// across sixty languages — grouped by language with English first. Only
/// the one chosen is downloaded, and an installed voice can be removed
/// again to get the space back.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/kokoro/model_store.dart';
import '../core/settings.dart';
import '../core/narrator.dart';
import '../core/voice/catalogue.dart';
import '../core/voice/narrators.dart';
import '../core/voice/piper_tts.dart';
import '../core/voice/engine_factory.dart';
import '../core/voice/voice_store.dart';
import 'theme.dart';

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({
    super.key,
    required this.settings,
    required this.catalogue,
    required this.store,
  });

  final Settings settings;
  final VoiceCatalogue catalogue;
  final VoiceStore store;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  GrimmicTheme get t => themeFor(widget.settings);

  String _search = '';
  final Map<String, double> _downloading = {};
  String _error = '';

  Narrators _narrators = Narrators.none;
  NarratorKind? _wantKind;
  /// Show all nine hundred rather than the handful on offer.
  bool _allNarrators = false;

  /// The "go to narrator no." box in the full list.
  final TextEditingController _goTo = TextEditingController();

  bool get _pinned => widget.settings.narratorPins.contains(_speaker);

  /// Keep this narrator on the front page of the picker, or stop keeping it.
  ///
  /// Which narrators are worth having is a matter of listening, and the
  /// app cannot listen. So the six it starts with are only a starting
  /// point: the reader pins the ones they actually like.
  void _togglePin() {
    final pins = List.of(widget.settings.narratorPins);
    if (!pins.remove(_speaker)) pins.add(_speaker);
    pins.sort();
    widget.settings.update((s) => s.narratorPins = pins);
    setState(() {});
  }

  void _goToNarrator(int last) {
    final n = int.tryParse(_goTo.text.trim());
    if (n == null) return;
    // the picker counts from one, the model from zero
    widget.settings.update((s) => s.voiceSpeaker = (n - 1).clamp(0, last));
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _measureRendered();
    narratorsFor(widget.settings.voice).then((n) {
      if (mounted) setState(() => _narrators = n);
    });
    _rejoinDownloads();
  }

  /// Pick up a download that was already running when this screen opened.
  ///
  /// It survives leaving the screen — three hundred megabytes is not
  /// something to throw away because someone pressed back — so coming back
  /// should show it where it actually is, not nothing at all.
  void _rejoinDownloads() {
    final model = ModelStore(widget.store.dir);
    if (!model.isDownloading) return;
    final at = model.liveProgress;
    _downloading[kokoroVoice.key] = at?.fraction ?? 0;
    // joining adds this screen as a listener and replays the last progress
    unawaited(_install(kokoroVoice));
  }

  /// Kokoro first, then every Piper voice. It is a different engine and a
  /// different download, but from the reader's side it is just a voice.
  List<VoiceInfo> get _all => [kokoroVoice, ...widget.catalogue.voices];

  List<VoiceInfo> get _shown {
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return _all;
    return _all
        .where((v) =>
            v.name.toLowerCase().contains(q) ||
            v.languageLabel.toLowerCase().contains(q) ||
            v.key.toLowerCase().contains(q))
        .toList();
  }

  /// The list, in the order it should be read: what is here, then the rest.
  ///
  /// One hundred and seventy-three voices sorted by language put the one
  /// the reader is actually using somewhere in the middle of a list of
  /// things they would have to download. The ones on the device are a
  /// handful, they are the only ones that can be read with right now, and
  /// so they go at the top.
  List<_Row> _rows(List<VoiceInfo> shown) {
    // one pass over the disk per build, not one per voice per build
    final here = <String>{
      for (final v in shown)
        if (_installed(v)) v.key,
    };
    final rows = <_Row>[];
    final mine = shown.where((v) => here.contains(v.key)).toList();
    if (mine.isNotEmpty) {
      rows.add(const _Row.header('On this device'));
      rows.addAll(mine.map(_Row.voice));
    }

    final rest = shown.where((v) => !here.contains(v.key)).toList();
    if (rest.isNotEmpty) {
      rows.add(_Row.header(mine.isEmpty ? 'Voices' : 'More voices to download'));
      String? lastLanguage;
      for (final v in rest) {
        if (v.languageLabel != lastLanguage) {
          lastLanguage = v.languageLabel;
          rows.add(_Row.header(v.languageLabel));
        }
        rows.add(_Row.voice(v));
      }
    }
    return rows;
  }

  Future<void> _install(VoiceInfo voice) async {
    setState(() {
      _error = '';
      _downloading[voice.key] = 0;
    });
    try {
      if (isKokoro(voice.key)) {
        final store = ModelStore(widget.store.dir);
        await store.download(onProgress: (p) {
          if (mounted) setState(() => _downloading[voice.key] = p.fraction);
        });
        if (!mounted) return;
        setState(() => _downloading.remove(voice.key));
        _choose(voice);
        return;
      }
      await widget.store.install(voice, onProgress: (p) {
        if (mounted) setState(() => _downloading[voice.key] = p.fraction);
      });
      if (!mounted) return;
      setState(() => _downloading.remove(voice.key));
      _choose(voice);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading.remove(voice.key);
        _error = '$e';
      });
    }
  }

  void _choose(VoiceInfo voice) {
    widget.settings.update((s) => s.voice = voice.key);
    setState(() {});
    narratorsFor(voice.key).then((n) {
      if (mounted) setState(() => _narrators = n);
    });
  }

  void _remove(VoiceInfo voice) {
    if (isKokoro(voice.key)) {
      ModelStore(widget.store.dir).remove();
    } else {
      widget.store.remove(voice.key);
    }
    if (widget.settings.voice == voice.key) {
      widget.settings.update((s) => s.voice = '');
    }
    setState(() {});
  }

  @override
  void dispose() {
    _goTo.dispose();
    // Let the audition engine go: it holds a loaded 75 MB model, and it
    // used to be left running when this screen closed.
    unawaited(_auditioning?.dispose());
    _auditioning = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chosen = widget.settings.voice;
    final shown = _shown;

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: [
            GrimmicHeader(
              title: 'Reading voice',
              theme: t,
              leading: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.chevron_left, color: t.fg),
                tooltip: 'Back',
              ),
            ),
            _nowReading(chosen),
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, gapS),
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                style: TextStyle(color: t.fg),
                decoration: InputDecoration(
                  hintText: 'Search voices and languages',
                  hintStyle: TextStyle(color: t.fgDim),
                  prefixIcon: Icon(Icons.search, color: t.fgDim),
                  filled: true,
                  fillColor: t.card,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: t.line)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: t.line)),
                ),
              ),
            ),
            if (_error.isNotEmpty)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: Text(_error,
                    style: TextStyle(color: t.accent, fontSize: textCaption)),
              ),
            Expanded(
              child: Builder(builder: (_) {
                final rows = _rows(shown);
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final row = rows[i];
                    return row.voice == null
                        ? Padding(
                            padding: EdgeInsets.fromLTRB(
                                gutter, gapL, gutter, gapXS),
                            child: Text(row.header!,
                                style: TextStyle(
                                    color: t.head,
                                    fontFamily: chromeFont,
                                    fontSize: textSection,
                                    fontWeight: FontWeight.bold)),
                          )
                        : _tile(row.voice!, chosen);
                  },
                );
              }),
            ),
            _footer(),
          ],
        ),
      ),
    );
  }

  bool _installed(VoiceInfo voice) => isKokoro(voice.key)
      ? ModelStore(widget.store.dir).file.existsSync() &&
          ModelStore(widget.store.dir).file.lengthSync() == voice.modelBytes
      : widget.store.isInstalled(voice);

  Widget _tile(VoiceInfo voice, String chosen) {
    final installed = _installed(voice);
    final progress = _downloading[voice.key];
    final isChosen = voice.key == chosen;

    // espeak's full tables are 18 MB and only the English part ships, so a
    // voice in another language would be handed English phonemes and read
    // its language with an English mouth. Saying so is better than that.
    final speakable = canPronounce(voice.languageCode);

    return ListTile(
      dense: true,
      enabled: speakable,
      onTap: !speakable
          ? null
          : progress != null
              ? null
              : installed
                  ? () => _choose(voice)
                  : () => _install(voice),
      leading: Icon(
        isChosen
            ? Icons.radio_button_checked
            : installed
                ? Icons.radio_button_unchecked
                : Icons.cloud_download_outlined,
        color: isChosen ? t.accent : t.fgDim,
        size: 20,
      ),
      title: Text(voice.name,
          style: TextStyle(
              color: isChosen ? t.accent : t.fg,
              fontSize: textBody,
              fontWeight: isChosen ? FontWeight.bold : FontWeight.normal)),
      subtitle: progress != null
          ? LinearProgressIndicator(
              value: progress, color: t.accent, backgroundColor: t.btnBg)
          : Text(
              isKokoro(voice.key)
                  // said plainly, because the download is 310 MB and the
                  // disappointment would otherwise arrive after it
                  ? 'the desktop voice · 310 MB · about four seconds of '
                      'work per second of speech on this device'
                  : !speakable
                  ? 'needs pronunciation tables this build does not carry'
                  : '${voice.quality} · '
                      '${(voice.modelBytes / 1024 / 1024).round()} MB'
                      '${installed ? ' · on this device' : ''}',
              style: TextStyle(
                  color: isKokoro(voice.key) && !installed ? t.fgDim : t.fgDim,
                  fontSize: textCaption)),
      isThreeLine: isKokoro(voice.key) && progress == null,
      trailing: installed
          ? IconButton(
              icon: Icon(Icons.delete_outline, size: 18, color: t.fgDim),
              tooltip: 'Remove',
              onPressed: () => _remove(voice),
            )
          : null,
    );
  }

  /// Which narrator, for a voice that carries many.
  int get _speaker => widget.settings.voiceSpeaker;

  /// A line worth hearing: ordinary prose, a proper name, and a comma, so
  /// the rhythm of the voice shows rather than just its timbre.
  static const String previewLine =
      'It is a truth universally acknowledged, that a single man in '
      'possession of a good fortune, must be in want of a wife.';

  String _previewing = '';

  /// What the preview is doing: loading the model, or speaking.
  String _previewStage = 'Reading…';

  /// The engine kept loaded between previews, and which voice it is.
  ///
  /// Auditioning nine hundred narrators cannot mean loading seventy-five
  /// megabytes nine hundred times — the narrator is an argument to each
  /// run, not a property of the model.
  TtsEngine? _auditioning;
  String _auditionKey = '';

  /// Read one line in this voice, here, without leaving for a book.
  ///
  /// Nine hundred narrators in one file is not a choice unless you can
  /// hear them; scrolling a list of numbers is not choosing.
  Future<void> _preview(VoiceInfo voice) async {
    if (_previewing.isNotEmpty) return;
    setState(() {
      _previewing = voice.key;
      // The first press of the session pays for loading seventy-five
      // megabytes of model. That took thirteen seconds on the tablet with
      // nothing on screen to say why, which reads as "this narrator is
      // broken" rather than "this is the first one".
      _previewStage = _auditionKey == voice.key ? 'Reading…' : 'Loading…';
    });
    try {
      if (_auditionKey != voice.key) {
        await _auditioning?.dispose();
        _auditioning = null;
        _auditioning = await buildPiperEngine(widget.store.root, voice.key,
            speaker: _speaker);
        _auditionKey = voice.key;
      }
      final engine = _auditioning;
      if (engine == null) throw Exception('that voice is not on the device');
      if (engine is PiperTts) engine.narrator = _speaker;
      await engine.configure(rate: widget.settings.speed);
      if (mounted) setState(() => _previewStage = 'Reading…');
      // A synthesis that never comes back used to leave this button saying
      // "Reading…" for ever, and every later press was ignored because one
      // was already in flight — a picker that could only be un-stuck by
      // leaving the screen.
      await engine.speak(previewLine).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      if (mounted) {
        setState(() => _error =
            'no. ${_speaker + 1} did not answer in a minute. Press it again '
            'to retry, or pick another narrator.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _previewing = '');
    }
  }

  String _kindWord(NarratorKind k) => switch (k) {
        NarratorKind.male => ' · male',
        NarratorKind.female => ' · female',
        NarratorKind.unsure => '',
      };

  /// The voice actually in use, at the top, with everything that belongs
  /// to it.
  ///
  /// All of this lived UNDER whichever row happened to be selected, a
  /// third of the way down a list of a hundred and seventy-three — so the
  /// narrator controls for a voice with nine hundred of them were hidden
  /// behind scrolling to find the row you had already chosen. What you are
  /// using is the first thing you want to see and the thing you are most
  /// likely to change.
  Widget _nowReading(String chosen) {
    final voice = _all.where((v) => v.key == chosen).firstOrNull;
    if (voice == null) {
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, gapM),
        child: Text('Reading in the system voice — choose one below.',
            style: TextStyle(color: t.fgDim, fontSize: textBody)),
      );
    }
    final many = voice.speakers > 1;
    return Container(
      margin: EdgeInsets.fromLTRB(gutter, 0, gutter, gapM),
      padding: EdgeInsets.all(gapM),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Reading in',
              style: TextStyle(color: t.fgDim, fontSize: textCaption)),
          const SizedBox(height: gapXS),
          Row(children: [
            Expanded(
              child: Text(voice.name,
                  style: TextStyle(
                      color: t.accent,
                      fontSize: textSection,
                      fontWeight: FontWeight.bold)),
            ),
            // only offered here when there is no narrator row below to
            // carry it — one card, one way to hear it
            if (!isKokoro(voice.key) && !many)
              TextButton.icon(
                onPressed: _previewing.isNotEmpty ? null : () => _preview(voice),
                icon: Icon(
                    _previewing == voice.key
                        ? Icons.hourglass_empty
                        : Icons.volume_up,
                    size: 16,
                    color: t.accent),
                label: Text(
                    _previewing == voice.key ? _previewStage : 'Hear this one',
                    style: TextStyle(color: t.accent, fontSize: textBody)),
              ),
          ]),
          if (many) _speakerRow(voice),
        ],
      ),
    );
  }

  /// Choosing among the narrators inside one model.
  Widget _speakerRow(VoiceInfo voice) {
    final last = voice.speakers - 1;
    void set(int to) => widget.settings.update(
        (s) => s.voiceSpeaker = to.clamp(0, last));

    // The six on offer, plus whichever one is in use if it is not among
    // them — a chosen narrator must never be invisible in its own picker.
    final offered = <int>[
      for (final n in widget.settings.narratorPins)
        if (n <= last) n,
    ];
    if (!offered.contains(_speaker)) offered.add(_speaker);
    offered.sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            _allNarrators
                ? '${voice.speakers} narrators in this voice'
                : 'Narrator',
            style: TextStyle(color: t.fgDim, fontSize: textCaption)),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            for (final n in offered)
              ChoiceChip(
                label: Text('no. ${n + 1}${_kindWord(_narrators.of(n))}',
                    style: const TextStyle(fontSize: textCaption)),
                selected: _speaker == n,
                selectedColor: t.accent,
                backgroundColor: t.btnBg,
                labelStyle:
                    TextStyle(color: _speaker == n ? t.accentFg : t.fg),
                onSelected: (_) => set(n),
              ),
          ]),
        ),
        Row(children: [
          TextButton.icon(
            onPressed: _previewing.isNotEmpty ? null : () => _preview(voice),
            icon: Icon(
                _previewing == voice.key
                    ? Icons.hourglass_empty
                    : Icons.volume_up,
                size: 16,
                color: t.accent),
            label: Text(
                _previewing == voice.key ? _previewStage : 'Hear this one',
                style: TextStyle(color: t.accent, fontSize: textCaption)),
          ),
          TextButton.icon(
            onPressed: _togglePin,
            icon: Icon(_pinned ? Icons.star : Icons.star_border,
                size: 16, color: t.accent),
            label: Text(_pinned ? 'Pinned' : 'Pin this one',
                style: TextStyle(color: t.accent, fontSize: textCaption)),
          ),
          const Spacer(),
          TextButton(
            onPressed: () => setState(() => _allNarrators = !_allNarrators),
            child: Text(
                _allNarrators ? 'Just the six' : 'All ${voice.speakers}…',
                style: TextStyle(color: t.fgDim, fontSize: textCaption)),
          ),
        ]),
        // Everything below is for the reader who wants to go through all
        // nine hundred. It stays out of the way until it is asked for.
        if (_allNarrators) ...[
          if (_narrators.count > 0)
            Wrap(spacing: 8, children: [
              for (final (kind, label) in [
                (null, 'All'),
                (NarratorKind.male, 'Male'),
                (NarratorKind.female, 'Female'),
              ])
                ChoiceChip(
                  label: Text(label,
                      style: const TextStyle(fontSize: textCaption)),
                  selected: _wantKind == kind,
                  selectedColor: t.accent,
                  backgroundColor: t.btnBg,
                  labelStyle: TextStyle(
                      color: _wantKind == kind ? t.accentFg : t.fg),
                  onSelected: (_) {
                    setState(() => _wantKind = kind);
                    if (kind != null && _narrators.of(_speaker) != kind) {
                      set(_narrators.next(_speaker, kind));
                    }
                  },
                ),
            ]),
          Row(children: [
            IconButton(
              onPressed: () =>
                  set(_narrators.next(_speaker, _wantKind, step: -1)),
              icon: Icon(Icons.chevron_left, color: t.fg, size: 20),
              tooltip: 'Previous narrator',
            ),
            SizedBox(
              width: 104,
              child: Text(
                  'no. ${_speaker + 1}${_kindWord(_narrators.of(_speaker))}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.fg, fontSize: textBody)),
            ),
            IconButton(
              onPressed: () => set(_narrators.next(_speaker, _wantKind)),
              icon: Icon(Icons.chevron_right, color: t.fg, size: 20),
              tooltip: 'Next narrator',
            ),
          ]),
          Slider(
            value: _speaker.toDouble().clamp(0, last.toDouble()),
            max: last.toDouble(),
            activeColor: t.accent,
            inactiveColor: t.line,
            onChanged: (v) => set(v.round()),
          ),
          // Scrubbing to a number you already know is nine hundred
          // guesses. Typing it is one.
          Row(children: [
            SizedBox(
              width: 108,
              child: TextField(
                controller: _goTo,
                keyboardType: TextInputType.number,
                style: TextStyle(color: t.fg, fontSize: textCaption),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'no. 1-${voice.speakers}',
                  hintStyle: TextStyle(color: t.fgDim, fontSize: textCaption),
                  enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: t.line)),
                ),
                onSubmitted: (_) => _goToNarrator(last),
              ),
            ),
            TextButton(
              onPressed: () => _goToNarrator(last),
              child: Text('Go',
                  style: TextStyle(color: t.accent, fontSize: textCaption)),
            ),
          ]),
        ],
      ],
    );
  }

  Widget _footer() {
    final used = widget.store.bytesOnDisk;
    final rendered = _rendered;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: gutter, vertical: gapS),
      decoration: BoxDecoration(
        color: t.bg,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  used == 0
                      ? 'No voices downloaded yet'
                      : '${(used / 1024 / 1024).round()} MB of voices on this '
                          'device',
                  style: TextStyle(color: t.fgDim, fontSize: textCaption),
                ),
              ),
              if (widget.settings.voice.isEmpty)
                Text('Using the system voice',
                    style: TextStyle(color: t.fgDim, fontSize: textCaption)),
            ],
          ),
          // Chapters rendered ahead are audio files, and they add up fast.
          // The reader who wonders where their storage went deserves to be
          // told here, next to the thing that made it.
          if (rendered > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                Expanded(
                  child: Text(
                    '${(rendered / 1024 / 1024).round()} MB of rendered '
                    'chapters',
                    style: TextStyle(color: t.fgDim, fontSize: textCaption),
                  ),
                ),
                TextButton(
                  onPressed: _clearRendered,
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: Text('Clear',
                      style: TextStyle(color: t.accent, fontSize: textCaption)),
                ),
              ]),
            ),
        ],
      ),
    );
  }

  /// How much rendered audio is on the device.
  ///
  /// Measured once and remembered. Walking a directory of hundreds of files
  /// is a disk read, and build() runs on every keystroke in the search box
  /// and every tick of a download's progress.
  int _rendered = 0;

  void _measureRendered() {
    final dir = renderCacheDir(widget.store.root);
    var total = 0;
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        try {
          total += f.lengthSync();
        } catch (_) {}
      }
    }
    if (mounted) setState(() => _rendered = total);
  }

  void _clearRendered() {
    final dir = renderCacheDir(widget.store.root);
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    _measureRendered();
  }
}

/// A line in the voice list: either a heading, or a voice.
class _Row {
  const _Row.header(this.header) : voice = null;
  const _Row.voice(this.voice) : header = null;
  final String? header;
  final VoiceInfo? voice;
}
