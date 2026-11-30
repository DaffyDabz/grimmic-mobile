/// Getting the Kokoro network onto the device.
///
/// The model is 310 MB, which is too much to put inside the app: it would
/// dominate the download, sit in the install whether or not the reader ever
/// turns the voice on, and make every rebuild painful. So it is fetched
/// once, on request, into the app's own storage — resumable, because 310 MB
/// over a phone connection will be interrupted, and checked against a known
/// hash, because a truncated model fails deep inside the runtime with
/// nothing that points at the real cause.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// kokoro-v1.0.onnx, fp32.
///
/// fp32 rather than a quantised build on purpose: int8 measured markedly
/// SLOWER than fp32 on ARM, and Kokoro degrades audibly under blind
/// quantisation.
const String kokoroModelName = 'kokoro-v1.0.onnx';
const int kokoroModelBytes = 325532387;

/// SHA-256 of the file the desktop app is using, taken from that copy.
const String kokoroModelSha256 =
    '7d5df8ecf7d4b1878015a32686053fd0eebe2bc377234608764cc0ef3636a6c5';

const String kokoroModelUrl =
    'https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx';

enum ModelState { missing, partial, ready }

class ModelProgress {
  const ModelProgress(this.received, this.total);
  final int received;
  final int total;

  double get fraction => total <= 0 ? 0 : (received / total).clamp(0.0, 1.0);
}

/// One download, and everyone watching it.
class _InFlight {
  late Future<File> future;
  final listeners = <void Function(ModelProgress)>[];
  ModelProgress? last;

  void emit(ModelProgress p) {
    last = p;
    // a copy: a listener that goes away mid-download would otherwise
    // change the list we are walking
    for (final l in List.of(listeners)) {
      l(p);
    }
  }
}

class ModelStore {
  ModelStore(this.dir, {http.Client? client})
      : _client = client ?? http.Client();

  /// Somewhere private and not backed up — the model is re-downloadable.
  final Directory dir;
  final http.Client _client;

  File get file => File(p.join(dir.path, kokoroModelName));
  File get _partial => File('${file.path}.part');

  /// Records the hash of a file we have already checked, so a 310 MB
  /// re-hash is not repeated on every launch.
  File get _stamp => File('${file.path}.ok');

  Future<ModelState> state() async {
    if (file.existsSync() && file.lengthSync() == kokoroModelBytes) {
      return ModelState.ready;
    }
    if (_partial.existsSync() && _partial.lengthSync() > 0) {
      return ModelState.partial;
    }
    return ModelState.missing;
  }

  /// How much of a interrupted download is already on disk.
  int get downloadedBytes =>
      _partial.existsSync() ? _partial.lengthSync() : 0;

  /// Downloads running right now, by the file they are writing.
  ///
  /// The model is three hundred megabytes. Backing out of the voice screen
  /// used to orphan the download — nothing cancelled it, but nothing could
  /// see it either — and coming back started a SECOND one appending to the
  /// same .part file. Two writers on one file is a corrupt model that then
  /// fails its hash after twenty minutes of downloading.
  ///
  /// One per file. Everyone who asks joins the one already running and gets
  /// its progress, including where it has got to already.
  static final Map<String, _InFlight> _running = {};

  /// Is something already fetching this model?
  bool get isDownloading => _running.containsKey(file.path);

  /// How far the download in flight has got, if there is one.
  ModelProgress? get liveProgress => _running[file.path]?.last;

  /// Fetch the model, resuming an interrupted attempt.
  ///
  /// Returns the finished file, or throws with a message worth showing.
  Future<File> download({
    void Function(ModelProgress)? onProgress,
    Future<void> Function()? verifyHook,
  }) {
    final key = file.path;
    final already = _running[key];
    if (already != null) {
      if (onProgress != null) {
        already.listeners.add(onProgress);
        // catch the newcomer up, so re-entering the screen does not show a
        // download apparently starting from nothing
        final last = already.last;
        if (last != null) onProgress(last);
      }
      return already.future;
    }

    final entry = _InFlight();
    if (onProgress != null) entry.listeners.add(onProgress);
    _running[key] = entry;
    entry.future = _download(onProgress: entry.emit, verifyHook: verifyHook)
        .whenComplete(() => _running.remove(key));
    return entry.future;
  }

  Future<File> _download({
    void Function(ModelProgress)? onProgress,
    Future<void> Function()? verifyHook,
  }) async {
    if (await state() == ModelState.ready) return file;
    if (!dir.existsSync()) dir.createSync(recursive: true);

    var have = downloadedBytes;
    // a part file bigger than the model is junk from a failed attempt
    if (have >= kokoroModelBytes) {
      _partial.deleteSync();
      have = 0;
    }

    final request = http.Request('GET', Uri.parse(kokoroModelUrl));
    if (have > 0) request.headers['Range'] = 'bytes=$have-';

    final response = await _client.send(request);
    if (have > 0 && response.statusCode == 200) {
      // the server ignored the range and is sending the whole file again
      have = 0;
      if (_partial.existsSync()) _partial.deleteSync();
    } else if (response.statusCode != 200 && response.statusCode != 206) {
      throw ModelDownloadException(
          'The model could not be fetched (${response.statusCode}).');
    }

    final sink = _partial.openSync(
        mode: have > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly);
    var received = have;
    try {
      await for (final chunk in response.stream) {
        sink.writeFromSync(chunk);
        received += chunk.length;
        onProgress?.call(ModelProgress(received, kokoroModelBytes));
      }
    } finally {
      sink.closeSync();
    }

    if (received != kokoroModelBytes) {
      // keep what arrived: the next attempt resumes from here
      throw ModelDownloadException(
          'The download stopped early — ${_mb(received)} of '
          '${_mb(kokoroModelBytes)}. Try again to pick up where it left off.');
    }

    if (verifyHook != null) await verifyHook();
    final digest = await sha256OfFile(_partial);
    if (digest != kokoroModelSha256) {
      _partial.deleteSync();
      throw ModelDownloadException(
          'The downloaded model was damaged and has been discarded.');
    }

    _partial.renameSync(file.path);
    _stamp.writeAsStringSync(jsonEncode({'sha256': digest}));
    return file;
  }

  /// Verify a model already on disk. Cheap after the first time.
  Future<bool> verify() async {
    if (!file.existsSync()) return false;
    if (file.lengthSync() != kokoroModelBytes) return false;
    if (_stamp.existsSync()) {
      try {
        final saved = jsonDecode(_stamp.readAsStringSync());
        if (saved is Map && saved['sha256'] == kokoroModelSha256) return true;
      } catch (_) {
        // fall through and hash it properly
      }
    }
    final digest = await sha256OfFile(file);
    if (digest != kokoroModelSha256) return false;
    _stamp.writeAsStringSync(jsonEncode({'sha256': digest}));
    return true;
  }

  /// Remove the model and anything half-downloaded.
  void remove() {
    for (final f in [file, _partial, _stamp]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  void close() => _client.close();
}

/// Hash without holding 310 MB in memory.
Future<String> sha256OfFile(File f) async {
  final digest = await f.openRead().transform(sha256).first;
  return digest.toString();
}

String _mb(int bytes) => '${(bytes / 1024 / 1024).round()} MB';

class ModelDownloadException implements Exception {
  const ModelDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}
