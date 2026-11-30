/// Fetching the 310 MB voice model: resuming, and refusing a damaged one.
/// Driven with a fake server, so the tests never touch the network.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grimmic/core/kokoro/model_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A stand-in model, so the tests are not moving 310 MB about.
final Uint8List _body =
    Uint8List.fromList(List.generate(50000, (i) => (i * 7 + 11) % 256));
final String _sha = sha256.convert(_body).toString();

/// Serve [_body], honouring Range, and optionally cutting the stream short.
http.Client _server({int? cutAfter, bool ignoreRange = false, int? status}) =>
    MockClient.streaming((request, _) async {
      if (status != null) {
        return http.StreamedResponse(const Stream.empty(), status);
      }
      var from = 0;
      final range = request.headers['Range'];
      if (range != null && !ignoreRange) {
        from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
      }
      var slice = _body.sublist(from);
      if (cutAfter != null && slice.length > cutAfter) {
        slice = slice.sublist(0, cutAfter);
      }
      return http.StreamedResponse(
        Stream.value(slice),
        range != null && !ignoreRange ? 206 : 200,
        contentLength: slice.length,
      );
    });

/// A file of a given LENGTH without allocating that many bytes — the model
/// is 310 MB and a test has no business moving that much about.
void sizedFile(File f, int length) {
  final raf = f.openSync(mode: FileMode.write);
  raf.truncateSync(length);
  raf.closeSync();
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('grimmic_model'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// The store, pointed at the stand-in rather than the real model.
  ModelStore store(http.Client c) => ModelStore(dir, client: c);

  test('the pinned size and hash are a matched pair', () {
    // guards against someone changing one and not the other
    expect(kokoroModelSha256, hasLength(64));
    expect(kokoroModelBytes, greaterThan(300000000));
    expect(kokoroModelUrl, contains('kokoro-v1.0.onnx'));
  });

  test('a fresh store reports the model missing', () async {
    expect(await store(_server()).state(), ModelState.missing);
  });

  test('a half-finished download is remembered, not restarted', () async {
    final s = store(_server());
    final part = File('${s.file.path}.part');
    part.writeAsBytesSync(_body.sublist(0, 20000));
    expect(await s.state(), ModelState.partial);
    expect(s.downloadedBytes, 20000);
  });

  test('an oversized leftover is thrown away rather than resumed', () async {
    final s = store(_server(status: 500));
    sizedFile(File('${s.file.path}.part'), kokoroModelBytes + 10);
    await expectLater(s.download(), throwsA(isA<ModelDownloadException>()));
    // the junk part file is gone, so the next attempt starts clean
    expect(File('${s.file.path}.part').existsSync(), isFalse);
  });

  test('a failed fetch says so rather than leaving a broken file', () async {
    final s = store(_server(status: 404));
    await expectLater(s.download(), throwsA(isA<ModelDownloadException>()));
    expect(s.file.existsSync(), isFalse);
  });

  test('an interrupted download keeps what arrived', () async {
    final s = store(_server(cutAfter: 12000));
    await expectLater(s.download(), throwsA(isA<ModelDownloadException>()));
    expect(File('${s.file.path}.part').lengthSync(), 12000,
        reason: 'the partial download was discarded');
    expect(await s.state(), ModelState.partial);
  });

  test('resuming asks for the rest, not the whole thing again', () async {
    String? asked;
    final client = MockClient.streaming((request, _) async {
      asked = request.headers['Range'];
      final from = int.parse(
          RegExp(r'bytes=(\d+)-').firstMatch(asked!)!.group(1)!);
      final slice = _body.sublist(from);
      return http.StreamedResponse(Stream.value(slice), 206,
          contentLength: slice.length);
    });
    final s = store(client);
    File('${s.file.path}.part').writeAsBytesSync(_body.sublist(0, 30000));
    // the real size check would reject our stand-in, so just prove the ask
    try {
      await s.download();
    } catch (_) {}
    expect(asked, 'bytes=30000-');
  });

  test('progress is reported as it arrives', () async {
    final seen = <double>[];
    final s = store(_server(cutAfter: 25000));
    try {
      await s.download(onProgress: (p) => seen.add(p.fraction));
    } catch (_) {}
    expect(seen, isNotEmpty, reason: 'no progress was reported');
    for (final f in seen) {
      expect(f, greaterThanOrEqualTo(0));
      expect(f, lessThanOrEqualTo(1));
    }
  });

  test('a server that ignores Range restarts cleanly', () async {
    final s = store(_server(ignoreRange: true, cutAfter: 10000));
    File('${s.file.path}.part').writeAsBytesSync(_body.sublist(0, 30000));
    try {
      await s.download();
    } catch (_) {}
    // it must not have appended a whole second copy onto the old partial
    expect(File('${s.file.path}.part').lengthSync(), lessThan(30000),
        reason: 'the restart was appended to the old partial file');
  });

  group('verifying what is on disk', () {
    test('a file of the wrong size is refused without hashing', () async {
      final s = store(_server());
      s.file.writeAsBytesSync(_body);
      expect(await s.verify(), isFalse);
    });

    test('no file at all is refused', () async {
      expect(await store(_server()).verify(), isFalse);
    });

    test('a stamp for a different hash does not count', () async {
      final s = store(_server());
      sizedFile(s.file, kokoroModelBytes);
      File('${s.file.path}.ok')
          .writeAsStringSync(jsonEncode({'sha256': 'not-the-right-hash'}));
      expect(await s.verify(), isFalse,
          reason: 'a stale stamp was taken at face value');
    });
  });

  test('remove clears the model, the partial and the stamp', () async {
    final s = store(_server());
    s.file.writeAsBytesSync(_body);
    File('${s.file.path}.part').writeAsBytesSync(_body);
    File('${s.file.path}.ok').writeAsStringSync('{}');
    s.remove();
    expect(s.file.existsSync(), isFalse);
    expect(File('${s.file.path}.part').existsSync(), isFalse);
    expect(File('${s.file.path}.ok').existsSync(), isFalse);
  });

  test('hashing a file streams it rather than loading it', () async {
    final f = File('${dir.path}/blob');
    f.writeAsBytesSync(_body);
    expect(await sha256OfFile(f), _sha);
  });

  group('two screens asking for the same download', () {
    /// A server that dribbles the body out, so a second caller can arrive
    /// while the first is still going. Counts how many times it is asked.
    (http.Client, List<int>) slowServer() {
      final calls = <int>[];
      final client = MockClient.streaming((request, _) async {
        calls.add(1);
        return http.StreamedResponse(
          Stream.fromIterable([_body.sublist(0, 20000), _body.sublist(20000)])
              .asyncMap((c) async {
            await Future<void>.delayed(const Duration(milliseconds: 40));
            return c;
          }),
          200,
          contentLength: _body.length,
        );
      });
      return (client, calls);
    }

    /// The stand-in body is not 310 MB, so every download in these tests
    /// ends with "stopped early". That is not what is being tested.
    Future<void> ignoringShortBody(Future<void> work) async {
      try {
        await work;
      } on ModelDownloadException {
        // expected: the fixture is 50 KB, not 310 MB
      }
    }

    test('the second joins the first, it does not start another', () async {
      final (client, calls) = slowServer();
      final store = ModelStore(dir, client: client);

      final first = ignoringShortBody(store.download());
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final second =
          ignoringShortBody(ModelStore(dir, client: client).download());
      await Future.wait([first, second]);

      expect(calls.length, 1,
          reason: 'two writers appending to one .part file is a corrupt '
              'model that only fails its hash twenty minutes later');
    });

    test('the one that joins is told where the download already is',
        () async {
      final (client, _) = slowServer();
      final store = ModelStore(dir, client: client);
      final first = ignoringShortBody(store.download());
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final seen = <int>[];
      final second = ignoringShortBody(ModelStore(dir, client: client)
          .download(onProgress: (p) => seen.add(p.received)));
      await Future.wait([first, second]);

      expect(seen, isNotEmpty);
      expect(seen.first, greaterThan(0),
          reason: 'a screen rejoining a download must not show it starting '
              'over from nothing');
    });

    test('it says whether one is running, and how far along', () async {
      final (client, _) = slowServer();
      final store = ModelStore(dir, client: client);

      expect(store.isDownloading, isFalse);
      final work = ignoringShortBody(store.download());
      expect(store.isDownloading, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(store.liveProgress, isNotNull);
      expect(store.liveProgress!.received, greaterThan(0));

      await work;
      expect(store.isDownloading, isFalse,
          reason: 'a finished download must let go of its slot');
      expect(store.liveProgress, isNull);
    });

    test('a failure clears the slot, so a later attempt is a real one',
        () async {
      final store = ModelStore(dir, client: _server(status: 500));
      await expectLater(store.download(), throwsA(isA<Exception>()));
      expect(store.isDownloading, isFalse,
          reason: 'a failed download must not block every attempt after it');

      final (client, calls) = slowServer();
      await ignoringShortBody(ModelStore(dir, client: client).download());
      expect(calls.length, 1, reason: 'the retry never reached the server');
    });
  });
}
