/// The voices actually on the device.
///
/// A voice is two files — the model and its config — kept under the app's
/// own storage by key, so several can be installed and switched between
/// without re-downloading. Sizes are checked against the published index,
/// because a truncated model does not fail politely: it fails inside the
/// runtime with nothing to say about why.
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'catalogue.dart';

class VoiceProgress {
  const VoiceProgress(this.received, this.total);
  final int received;
  final int total;
  double get fraction => total <= 0 ? 0 : (received / total).clamp(0.0, 1.0);
}

class VoiceDownloadException implements Exception {
  const VoiceDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VoiceStore {
  VoiceStore(this.root, {http.Client? client})
      : _client = client ?? http.Client();

  /// Somewhere private; voices are re-downloadable.
  final Directory root;
  final http.Client _client;

  Directory get dir => Directory(p.join(root.path, 'voices'));

  /// The voice that ships inside the app, ready without a download.
  static const String bundledKey = 'en_US-libritts_r-medium';

  /// Unpack the bundled voice into the voice folder, once.
  ///
  /// Every other voice is fetched over the network, which is fine for a
  /// second or third voice but a poor way to meet a reader: a fresh
  /// install with no wifi could not read a word. This one is in the app,
  /// so it can.
  ///
  /// Copied out rather than read from the bundle because the ONNX runtime
  /// wants a real file on disk, and because the store's whole model —
  /// install, remove, measure — is built on files.
  Future<bool> unpackBundled({
    required Future<List<int>> Function(String assetPath) load,
  }) async {
    final model = modelFile(bundledKey);
    final config = configFile(bundledKey);
    if (model.existsSync() && model.lengthSync() > 0 &&
        config.existsSync() && config.lengthSync() > 0) {
      return false;                     // already here; nothing to do
    }
    if (!dir.existsSync()) dir.createSync(recursive: true);
    const from = 'assets/tts/voices/$bundledKey';
    // The model lands under a temporary name and is renamed at the end, so
    // an install interrupted half way never leaves a truncated voice that
    // looks complete — the failure mode this store exists to avoid.
    final part = _partial(bundledKey);
    try {
      config.writeAsBytesSync(await load('$from.onnx.json'), flush: true);
      part.writeAsBytesSync(await load('$from.onnx'), flush: true);
      part.renameSync(model.path);
      return true;
    } catch (_) {
      for (final f in [part, config]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
      return false;
    }
  }

  File modelFile(String key) => File(p.join(dir.path, '$key.onnx'));
  File configFile(String key) => File(p.join(dir.path, '$key.onnx.json'));
  File _partial(String key) => File('${modelFile(key).path}.part');

  /// Is this voice ready to read with?
  bool isInstalled(VoiceInfo voice) {
    final model = modelFile(voice.key);
    final config = configFile(voice.key);
    if (!model.existsSync() || !config.existsSync()) return false;
    if (config.lengthSync() <= 0) return false;
    // the published size is the cheapest honest check there is
    return voice.modelBytes <= 0 || model.lengthSync() == voice.modelBytes;
  }

  /// Every voice key with files on disk, whether or not they are complete.
  List<String> installedKeys() {
    if (!dir.existsSync()) return const [];
    return dir
        .listSync()
        .whereType<File>()
        .map((f) => p.basename(f.path))
        .where((n) => n.endsWith('.onnx'))
        .map((n) => n.substring(0, n.length - '.onnx'.length))
        .toList()
      ..sort();
  }

  int get bytesOnDisk {
    if (!dir.existsSync()) return 0;
    var total = 0;
    for (final f in dir.listSync().whereType<File>()) {
      try {
        total += f.lengthSync();
      } catch (_) {}
    }
    return total;
  }

  /// Fetch a voice, resuming an interrupted attempt.
  Future<void> install(VoiceInfo voice,
      {void Function(VoiceProgress)? onProgress}) async {
    if (isInstalled(voice)) return;
    if (!dir.existsSync()) dir.createSync(recursive: true);

    // the config is small; get it first so a half-installed voice is
    // always the model, never the description of it
    await _fetchConfig(voice);

    final part = _partial(voice.key);
    var have = part.existsSync() ? part.lengthSync() : 0;
    if (voice.modelBytes > 0 && have >= voice.modelBytes) {
      part.deleteSync();
      have = 0;
    }

    final request = http.Request('GET', Uri.parse(voice.modelUrl));
    if (have > 0) request.headers['Range'] = 'bytes=$have-';
    final response = await _client.send(request);

    if (have > 0 && response.statusCode == 200) {
      // the range was ignored: start again rather than append
      have = 0;
      if (part.existsSync()) part.deleteSync();
    } else if (response.statusCode != 200 && response.statusCode != 206) {
      throw VoiceDownloadException(
          'could not fetch ${voice.name} (${response.statusCode})');
    }

    final sink =
        part.openSync(mode: have > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly);
    var received = have;
    try {
      await for (final chunk in response.stream) {
        sink.writeFromSync(chunk);
        received += chunk.length;
        onProgress?.call(VoiceProgress(received, voice.modelBytes));
      }
    } finally {
      sink.closeSync();
    }

    if (voice.modelBytes > 0 && received != voice.modelBytes) {
      throw VoiceDownloadException(
          'the download of ${voice.name} stopped early — try again to '
          'pick up where it left off');
    }
    part.renameSync(modelFile(voice.key).path);
  }

  Future<void> _fetchConfig(VoiceInfo voice) async {
    final file = configFile(voice.key);
    if (file.existsSync() && file.lengthSync() > 0) return;
    final r = await _client.get(Uri.parse(voice.configUrl));
    if (r.statusCode != 200 || r.bodyBytes.isEmpty) {
      throw VoiceDownloadException(
          'could not fetch the description of ${voice.name}');
    }
    file.writeAsBytesSync(r.bodyBytes);
  }

  /// Delete a voice and anything half-downloaded of it.
  void remove(String key) {
    for (final f in [modelFile(key), configFile(key), _partial(key)]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  void close() => _client.close();
}
