/// Reading ahead of the voice.
///
/// A voice that synthesises faster than it speaks needs none of this: the
/// next sentence is always ready. Kokoro on a mid-range tablet is the other
/// case — it takes about four seconds of work per second of speech — and
/// without help that means a long silence between every sentence.
///
/// It cannot be fixed, only hidden, and only for a while: if generation is
/// slower than playback the buffer drains no matter how it is scheduled.
/// What a head start buys is a stretch of unbroken reading at the front,
/// which is the difference between "unusable" and "start it and go and make
/// a cup of tea".
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

/// One sentence, rendered and waiting.
class RenderedSentence {
  const RenderedSentence(this.index, this.wav);
  final int index;
  final Uint8List wav;
}

/// Renders sentences ahead of the one being spoken.
class Lookahead {
  Lookahead({
    required this.render,
    this.depth = 3,
  });

  /// Turn sentence [index] into playable audio, or null if it cannot.
  final Future<Uint8List?> Function(int index) render;

  /// How many sentences to keep ready. Deeper means a longer unbroken run
  /// at the start and more work done that may never be heard, since the
  /// reader can jump away at any moment.
  final int depth;

  final Queue<RenderedSentence> _ready = Queue();
  final Set<int> _inFlight = {};
  Completer<void>? _waiting;
  bool _closed = false;

  int get readyCount => _ready.length;
  bool get isIdle => _inFlight.isEmpty;

  /// Start filling from [from] onwards, discarding anything already
  /// rendered that is no longer wanted — a jump makes the queue worthless.
  void restartAt(int from, {int? total}) {
    _ready.clear();
    _inFlight.clear();
    _fill(from, total);
  }

  void _fill(int from, int? total) {
    if (_closed) return;
    for (var i = 0; i < depth; i++) {
      final index = from + _ready.length + _inFlight.length;
      if (total != null && index >= total) break;
      if (_ready.any((r) => r.index == index)) continue;
      if (!_inFlight.add(index)) continue;
      unawaited(_renderOne(index, from, total));
    }
  }

  Future<void> _renderOne(int index, int from, int? total) async {
    try {
      final wav = await render(index);
      if (_closed) return;
      if (wav != null && wav.isNotEmpty) {
        _ready.add(RenderedSentence(index, wav));
        // keep them in reading order: they finish out of order
        final sorted = _ready.toList()
          ..sort((a, b) => a.index.compareTo(b.index));
        _ready
          ..clear()
          ..addAll(sorted);
      }
    } catch (_) {
      // a sentence that will not render must not stall the queue
    } finally {
      _inFlight.remove(index);
      final waiting = _waiting;
      if (waiting != null && !waiting.isCompleted) waiting.complete();
      _fill(from, total);
    }
  }

  /// The audio for [index], waiting for it if it is still being made.
  /// Null when it cannot be produced at all.
  Future<Uint8List?> take(int index) async {
    while (!_closed) {
      while (_ready.isNotEmpty && _ready.first.index < index) {
        _ready.removeFirst(); // the reader moved on past it
      }
      if (_ready.isNotEmpty && _ready.first.index == index) {
        return _ready.removeFirst().wav;
      }
      if (_inFlight.isEmpty && !_inFlight.contains(index)) {
        // nothing coming: ask for it directly
        return render(index);
      }
      final waiting = _waiting ??= Completer<void>();
      await waiting.future;
      _waiting = null;
    }
    return null;
  }

  void close() {
    _closed = true;
    _ready.clear();
    _inFlight.clear();
    final waiting = _waiting;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }
}
