@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_documents.dart';

const MethodChannel _paths = MethodChannel('plugins.flutter.io/path_provider');

final class _SlowlyDeletedFile extends Fake implements File {
  _SlowlyDeletedFile(this._deletion);

  final Future<FileSystemEntity> _deletion;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _deletion;
}

/// Counts the writes of a cache's list that are still running.
final class _ListWrites extends IOOverrides {
  int running = 0;

  @override
  File createFile(String path) {
    final File file = super.createFile(path);
    return path.endsWith('index.next') ? _WatchedList(file, this) : file;
  }

  /// Runs [write] outside the fake clock of a widget test, where it might never end.
  Future<T> watch<T>(Future<T> Function() write) {
    final Completer<T> result = Completer<T>();
    running++;
    Zone.root.run(
      () => write()
          .then(result.complete, onError: result.completeError)
          .whenComplete(() => running--),
    );
    return result.future;
  }
}

final class _WatchedList extends Fake implements File {
  _WatchedList(this._file, this._writes);

  final File _file;
  final _ListWrites _writes;

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => _writes.watch(
    () => _file.writeAsString(contents, mode: mode, encoding: encoding, flush: flush),
  );

  @override
  Future<File> rename(String newPath) => _writes.watch(() => _file.rename(newPath));
}

void main() {
  final TestWidgetsFlutterBinding binding = TestWidgetsFlutterBinding.ensureInitialized();

  late Directory caches;
  late _ListWrites writes;
  late HttpServer server;
  late String origin;
  late List<HttpHeaders> requests;
  late FakePlatform platform;
  late void Function(HttpRequest request) answer;
  late String body;
  late bool stall;
  late bool unfinished;
  late Future<void> Function(int request) before;
  late Map<String, String> headers;
  int runs = 0;
  late String name;

  Directory folderOf(String name) =>
      Directory('${caches.path}/flutter_pdfview/${sha256.convert(utf8.encode(jsonEncode(name)))}');

  List<String> savedFiles() => <String>[
    if (folderOf(name).existsSync())
      for (final FileSystemEntity file in folderOf(name).listSync())
        if (file.path.endsWith('.pdf')) file.path,
  ];

  /// Waits until the cache has written its list, which takes long on a slow disk.
  Future<void> saved() async {
    do {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    } while (writes.running > 0);
  }

  /// Continues with the files of [name] under a name this process has not used,
  /// so that they are read from the disk as in a new run of the app.
  Future<void> restart() async {
    await saved();
    final String next = 'run ${runs++}';
    folderOf(name).renameSync(folderOf(next).path);
    name = next;
  }

  setUp(() async {
    HttpOverrides.global = null;
    IOOverrides.global = writes = _ListWrites();
    caches = Directory.systemTemp.createTempSync('pdf_cache_test');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _paths,
      (MethodCall call) async => caches.path,
    );
    platform = FakePlatform.install();
    name = 'run ${runs++}';
    requests = <HttpHeaders>[];
    body = '%PDF-1.4 first';
    stall = false;
    unfinished = false;
    before = (int request) => Future<void>.value();
    headers = <String, String>{'cache-control': 'max-age=60'};
    answer = (HttpRequest request) {
      headers.forEach(request.response.headers.set);
      request.response.write(body);
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    server.listen((HttpRequest request) async {
      requests.add(request.headers);
      if (stall) return;
      await before(requests.length);
      answer(request);
      if (unfinished) return request.response.flush();
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await saved();
    IOOverrides.global = null;
    caches.deleteSync(recursive: true);
  });

  /// Opens the document as a new view would, and returns what the viewer reads.
  Future<String> open({
    int maxEntries = 50,
    Duration duration = const Duration(days: 7),
    String path = 'a.pdf',
    Map<String, String>? headers,
    String? cacheKey,
  }) async {
    final PdfDocument document = await PdfDocument.open(
      PdfSource.network(
        Uri.parse('$origin/$path'),
        headers: headers,
        cacheKey: cacheKey,
        cache: PdfDownloadCache.persistent(name: name, maxEntries: maxEntries, duration: duration),
      ),
    );
    final String text = File(platform.opened.last.filePath!).readAsStringSync();
    await document.close();
    return text;
  }

  Matcher refusedWith(String status) => throwsA(
    isA<PdfDocumentException>().having(
      (PdfDocumentException e) => '$e',
      'message',
      contains(status),
    ),
  );

  test('a document opens after a restart without a request', () async {
    expect(await open(), '%PDF-1.4 first');
    await restart();
    expect(await open(), '%PDF-1.4 first');
    expect(requests, hasLength(1));
  });

  test('an expired document opens when the server cannot be reached', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    await restart();
    await server.close(force: true);
    expect(await open(), '%PDF-1.4 first');
  });

  test('an expired document opens when the server fails', () async {
    headers['cache-control'] = 'max-age=0';
    await open();
    answer = (HttpRequest request) => request.response.statusCode = 503;
    expect(await open(), '%PDF-1.4 first');
  });

  test('an unchanged document is not downloaded again', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open();
    await restart();
    answer = (HttpRequest request) {
      request.response.statusCode = HttpStatus.notModified;
      request.response.headers.set('cache-control', 'max-age=60');
    };
    expect(await open(), '%PDF-1.4 first');
    expect(requests.last.value('if-none-match'), '"1"');
    await restart();
    expect(await open(), '%PDF-1.4 first');
    expect(requests, hasLength(2), reason: 'the answer made it fresh again');
  });

  test('a changed document replaces the saved one', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    body = '%PDF-1.4 second';
    expect(await open(), '%PDF-1.4 second');
    await restart();
    await server.close(force: true);
    expect(await open(), '%PDF-1.4 second');
    expect(savedFiles(), hasLength(1));
  });

  test('a document the server refuses is not shown, now or offline', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    answer = (HttpRequest request) => request.response.statusCode = 403;
    await expectLater(open(), refusedWith('403'));
    await restart();
    expect(savedFiles(), isEmpty);
    await server.close(force: true);
    await expectLater(open(), throwsA(isA<PdfDocumentException>()));
  });

  test('an expired sign-in does not lose the saved document', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    answer = (HttpRequest request) => request.response.statusCode = 401;
    await expectLater(open(), refusedWith('401'));
    await server.close(force: true);
    expect(await open(), '%PDF-1.4 first');
  });

  test('a sign-in page does not replace the saved document', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    body = '<html>Welcome to our Wi-Fi</html>';
    expect(await open(), '%PDF-1.4 first');
  });

  test('an HTML page that mentions %PDF does not replace the saved document', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    body = '<html>Cannot display %PDF-1.4 files</html>';
    expect(await open(), '%PDF-1.4 first');
  });

  test('an unchanged document keeps its policy when the answer has none', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open();
    answer = (HttpRequest request) => request.response.statusCode = HttpStatus.notModified;
    await open();
    await restart();
    await open();
    expect(requests, hasLength(3), reason: 'no-cache still means asking every time');
  });

  test('no-store on an unchanged document removes it', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open();
    answer = (HttpRequest request) {
      request.response.statusCode = HttpStatus.notModified;
      request.response.headers.set('cache-control', 'no-store');
    };
    expect(await open(), '%PDF-1.4 first');
    await restart();
    expect(savedFiles(), isEmpty);
  });

  test('a cacheKey that moves to another address downloads the document', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open(cacheKey: 'k');
    await open(path: 'a.pdf?signature=2', cacheKey: 'k');
    expect(requests.last.value('if-none-match'), '"1"');
    await open(path: 'b.pdf', cacheKey: 'k');
    expect(requests.last.value('if-none-match'), isNull);
  });

  test('a server that stops answering does not keep the saved document away', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    stall = true;
    expect(await open(), '%PDF-1.4 first');
  });

  test('a proxy that never answers does not keep the saved document away', () async {
    headers['cache-control'] = 'no-cache';
    await open(cacheKey: 'a');
    final ServerSocket proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final StreamSubscription<Socket> silent = proxy.listen((_) {});
    final PdfSource source = PdfSource.network(
      Uri.parse('https://example.com/a.pdf'),
      cacheKey: 'a',
      cache: PdfDownloadCache.persistent(name: name),
    );
    final PdfDocument document = await HttpOverrides.runZoned(
      () => PdfDocument.open(source),
      findProxyFromEnvironment: (_, _) => 'PROXY 127.0.0.1:${proxy.port}',
    );
    expect(File(platform.opened.last.filePath!).readAsStringSync(), '%PDF-1.4 first');
    await document.close();
    await silent.cancel();
    await proxy.close();
  });

  test('a refusal also counts for a request that fails later', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    final Completer<void> refused = Completer<void>();
    before = (int request) => request == 2 ? refused.future : Future<void>.value();
    answer = (HttpRequest request) => request.response.statusCode = refused.isCompleted ? 503 : 403;
    final Future<String> slow = open();
    final Future<void> slowFails = expectLater(slow, throwsA(isA<PdfDocumentException>()));
    while (requests.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await expectLater(open(), refusedWith('403'));
    refused.complete();
    await slowFails;
  });

  test('a refusal also counts for a request that hears "unchanged" later', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open();
    final Completer<void> refused = Completer<void>();
    before = (int request) => request == 2 ? refused.future : Future<void>.value();
    bool unchanged = false;
    answer = (HttpRequest request) {
      request.response.statusCode = unchanged ? HttpStatus.notModified : 403;
      unchanged = false;
    };
    final Future<void> slowFails = expectLater(open(), refusedWith('403'));
    while (requests.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await expectLater(open(), refusedWith('403'));
    unchanged = true;
    refused.complete();
    await slowFails;
    expect(requests, hasLength(4), reason: 'it asked again without the saved document');
  });

  /// Opens the document twice at once. The server answers the first request with
  /// [late], after the second got [early] and [between] ran.
  Future<Object> openBehind({
    required void Function(HttpResponse response) early,
    required void Function(HttpResponse response) late,
    Future<void> Function()? between,
    void Function(HttpResponse response)? then,
  }) async {
    final int first = requests.length + 1;
    final Completer<void> answered = Completer<void>();
    before = (int request) => request == first ? answered.future : Future<void>.value();
    void Function(HttpResponse response) next = early;
    answer = (HttpRequest request) {
      final void Function(HttpResponse response) current = next;
      next = then ?? early;
      current(request.response);
    };
    final Future<Object> slow = open().then<Object>(
      (String text) => text,
      onError: (Object error) => error,
    );
    while (requests.length < first) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await open().then<void>((_) {}, onError: (Object _) {});
    await between?.call();
    next = late;
    answered.complete();
    return slow;
  }

  test('clear does not hide a refusal from a waiting request', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open();
    final Object result = await openBehind(
      early: (HttpResponse response) => response.statusCode = 403,
      between: () => PdfDownloadCache.persistent(name: name).clear(),
      late: (HttpResponse response) => response.statusCode = HttpStatus.notModified,
    );
    expect(result, isNot(isA<String>()));
    expect(savedFiles(), isEmpty);
  });

  test('a download that ends after a refusal is not saved', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    final Object result = await openBehind(
      early: (HttpResponse response) => response.statusCode = 403,
      late: (HttpResponse response) => response.write('%PDF-1.4 late'),
    );
    expect(result, '%PDF-1.4 late', reason: 'the server allowed this request');
    await saved();
    expect(savedFiles(), isEmpty);
  });

  test('a first download that ends after a refusal is not saved either', () async {
    headers['cache-control'] = 'no-cache';
    final Object result = await openBehind(
      early: (HttpResponse response) => response
        ..headers.set('cache-control', 'no-cache')
        ..write('%PDF-1.4 early'),
      between: () async {
        before = (int request) => Future<void>.value();
        await expectLater(open(), throwsA(isA<PdfDocumentException>()));
      },
      late: (HttpResponse response) => response.write('%PDF-1.4 late'),
      then: (HttpResponse response) => response.statusCode = 403,
    );
    expect(result, '%PDF-1.4 late', reason: 'the server allowed this request');
    await saved();
    expect(savedFiles(), isEmpty);
  });

  test('a refusal from before clear leaves the document of a new sign-in alone', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    await openBehind(
      early: (HttpResponse response) => response.write('%PDF-1.4 old'),
      between: () async {
        await PdfDownloadCache.persistent(name: name).clear();
        before = (int request) => Future<void>.value();
        expect(await open(), '%PDF-1.4 new');
      },
      then: (HttpResponse response) => response.write('%PDF-1.4 new'),
      late: (HttpResponse response) => response.statusCode = 403,
    );
    await saved();
    expect(savedFiles(), hasLength(1));
  });

  test('a 304 without a cache is an error', () async {
    answer = (HttpRequest request) => request.response.statusCode = HttpStatus.notModified;
    await expectLater(
      PdfDocument.open(
        PdfSource.network(
          Uri.parse('$origin/a.pdf'),
          headers: const <String, String>{'If-None-Match': '"1"'},
        ),
      ),
      refusedWith('304'),
    );
  });

  test('a refusal removes the document that another request saved meanwhile', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    final Object result = await openBehind(
      early: (HttpResponse response) => response.write('%PDF-1.4 second'),
      late: (HttpResponse response) => response.statusCode = 403,
    );
    expect(result, isNot(isA<String>()));
    await saved();
    expect(savedFiles(), isEmpty);
  });

  test('no-store leaves the document that another request saved meanwhile', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    final Object result = await openBehind(
      early: (HttpResponse response) => response
        ..headers.set('cache-control', 'no-cache')
        ..write('%PDF-1.4 second'),
      late: (HttpResponse response) => response
        ..headers.set('cache-control', 'no-store')
        ..write('%PDF-1.4 late'),
    );
    expect(result, '%PDF-1.4 late');
    await restart();
    await server.close(force: true);
    expect(await open(), '%PDF-1.4 second');
  });

  test('a slow download does not replace a newer document', () async {
    final Object result = await openBehind(
      early: (HttpResponse response) => response
        ..headers.set('cache-control', 'max-age=60')
        ..write('%PDF-1.4 second'),
      late: (HttpResponse response) => response
        ..headers.set('cache-control', 'max-age=60')
        ..write('%PDF-1.4 late'),
    );
    expect(result, '%PDF-1.4 late');
    expect(await open(), '%PDF-1.4 second');
    expect(requests, hasLength(2));
  });

  test('a slow download is not saved after a newer no-store', () async {
    await openBehind(
      early: (HttpResponse response) => response
        ..headers.set('cache-control', 'no-store')
        ..write('%PDF-1.4 second'),
      late: (HttpResponse response) => response
        ..headers.set('cache-control', 'max-age=60')
        ..write('%PDF-1.4 late'),
    );
    await saved();
    expect(savedFiles(), isEmpty);
  });

  test('a slow "unchanged" does not replace a newer policy', () async {
    headers = <String, String>{'cache-control': 'no-cache', 'etag': '"1"'};
    await open();
    void Function(HttpResponse) unchanged(String policy) =>
        (HttpResponse response) => response
          ..statusCode = HttpStatus.notModified
          ..headers.set('cache-control', policy);
    final Object result = await openBehind(
      early: unchanged('no-cache'),
      late: unchanged('max-age=60'),
    );
    expect(result, '%PDF-1.4 first');
    await open();
    expect(requests, hasLength(4), reason: 'no-cache means asking every time');
  });

  test('"unchanged" from another redirect target does not count', () async {
    String target = 'first';
    answer = (HttpRequest request) {
      final HttpResponse response = request.response;
      if (request.uri.path == '/latest.pdf') {
        response.statusCode = HttpStatus.found;
        response.headers.set('location', '/$target.pdf');
        return;
      }
      response.headers
        ..set('cache-control', 'no-cache')
        ..set('etag', '"1"');
      if (request.headers.value('if-none-match') == '"1"') {
        response.statusCode = HttpStatus.notModified;
      } else {
        response.write('%PDF-1.4 $target');
      }
    };
    expect(await open(path: 'latest.pdf'), '%PDF-1.4 first');
    expect(await open(path: 'latest.pdf'), '%PDF-1.4 first');
    expect(requests, hasLength(4), reason: 'the first target was asked whether it changed');
    target = 'second';
    final List<String> together = await Future.wait(<Future<String>>[
      open(path: 'latest.pdf'),
      open(path: 'latest.pdf'),
    ]);
    expect(together, everyElement('%PDF-1.4 second'));
  });

  test('time that a document spent in a CDN counts', () async {
    headers['age'] = '60';
    await open();
    await open();
    expect(requests, hasLength(2));
  });

  test('a cacheKey is not mistaken for the URL of another document', () async {
    await open(path: 'a.pdf');
    await open(path: 'b.pdf', cacheKey: '$origin/a.pdf');
    expect(requests, hasLength(2));
  });

  test('conditions and ranges in the headers of the app are not sent', () async {
    await open(
      headers: <String, String>{'If-None-Match': '"mine"', 'Range': 'bytes=0-9', 'X-App': 'yes'},
    );
    expect(requests.single.value('range'), isNull);
    expect(requests.single.value('if-none-match'), isNull);
    expect(requests.single.value('x-app'), 'yes');
  });

  test('a sign-in page after a replacement opens the new document', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    final Object result = await openBehind(
      early: (HttpResponse response) => response
        ..headers.set('cache-control', 'no-cache')
        ..write('%PDF-1.4 second'),
      late: (HttpResponse response) => response.write('<html>Wi-Fi</html>'),
    );
    expect(result, '%PDF-1.4 second');
  });

  test('a refusal counts even if its page never ends', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    unfinished = true;
    answer = (HttpRequest request) => request.response
      ..statusCode = 403
      ..contentLength = 1000
      ..write('Sorry');
    await expectLater(open(), refusedWith('403'));
    expect(savedFiles(), isEmpty);
  });

  test('a shorter duration also applies to saved documents', () async {
    await open();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await open(duration: const Duration(milliseconds: 20));
    expect(requests, hasLength(2));
  });

  test('a lower maxEntries also applies offline', () async {
    headers['cache-control'] = 'no-cache';
    for (final String path in <String>['a.pdf', 'b.pdf', 'c.pdf']) {
      await open(path: path);
    }
    await restart();
    await server.close(force: true);
    expect(await open(path: 'b.pdf', maxEntries: 1), '%PDF-1.4 first');
    await restart();
    expect(savedFiles(), hasLength(1));
  });

  test('clear finds files that could not be deleted earlier', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    answer = (HttpRequest request) => request.response.statusCode = 403;
    await Process.run('chmod', <String>['500', folderOf(name).path]);
    await open().then<void>((_) {}, onError: (Object _) {});
    await saved();
    expect(savedFiles(), hasLength(1), reason: 'it could not be deleted');
    await Process.run('chmod', <String>['700', folderOf(name).path]);
    await PdfDownloadCache.persistent(name: name).clear();
    expect(savedFiles(), isEmpty);
  }, skip: Platform.isWindows);

  test('clear does not miss a file whose deletion is still running', () async {
    final PdfDownloadCache cache = PdfDownloadCache.persistent(name: name);
    final PdfDocument document = await PdfDocument.open(
      PdfSource.network(Uri.parse('$origin/a.pdf'), cache: cache),
    );
    await cache.clear();
    expect(savedFiles(), hasLength(1), reason: 'it is still open');
    final Completer<FileSystemEntity> deletion = Completer<FileSystemEntity>();
    await IOOverrides.runZoned(
      document.close,
      createFile: (String path) => _SlowlyDeletedFile(deletion.future),
    );
    await cache.clear();
    expect(savedFiles(), isEmpty);
    deletion.completeError(const FileSystemException('busy'));
  });

  test('clear does not miss files that another clear is deleting', () async {
    await open(path: 'a.pdf');
    await open(path: 'b.pdf');
    final PdfDownloadCache cache = PdfDownloadCache.persistent(name: name);
    final Completer<FileSystemEntity> deletion = Completer<FileSystemEntity>();
    final Future<void> first = IOOverrides.runZoned(
      cache.clear,
      createFile: (String path) => path.endsWith('.pdf')
          ? _SlowlyDeletedFile(deletion.future)
          : Zone.root.run(() => File(path)),
    );
    await cache.clear();
    expect(savedFiles(), isEmpty);
    deletion.complete(caches);
    await first;
  });

  test('a lower maxEntries also applies to documents of earlier runs', () async {
    for (final String path in <String>['a.pdf', 'b.pdf', 'c.pdf']) {
      await open(path: path);
    }
    await restart();
    await open(path: 'a.pdf', maxEntries: 1);
    await restart();
    expect(requests, hasLength(3));
    expect(savedFiles(), hasLength(1));
  });

  test('clear works again once the folder can be opened', () async {
    await open();
    await restart();
    await Process.run('chmod', <String>['000', folderOf(name).path]);
    final PdfDownloadCache cache = PdfDownloadCache.persistent(name: name);
    final PdfDocument opened = await PdfDocument.open(
      PdfSource.network(Uri.parse('$origin/a.pdf'), cache: cache),
    );
    final File file = File(platform.opened.last.filePath!);
    await expectLater(cache.clear(), throwsA(isA<FileSystemException>()));
    expect(file.existsSync(), isTrue, reason: 'it is still open');
    await Process.run('chmod', <String>['700', folderOf(name).path]);
    await cache.clear();
    expect(savedFiles(), isEmpty);
    expect(file.existsSync(), isTrue, reason: 'it is still open');
    await opened.close();
  }, skip: Platform.isWindows);

  test('two calls of clear both wait until the folder can be opened', () async {
    await open();
    await restart();
    await Process.run('chmod', <String>['000', folderOf(name).path]);
    await open();
    await Process.run('chmod', <String>['700', folderOf(name).path]);
    final PdfDownloadCache cache = PdfDownloadCache.persistent(name: name);
    final Future<void> first = cache.clear();
    await cache.clear();
    expect(savedFiles(), isEmpty);
    await first;
  }, skip: Platform.isWindows);

  test('a file that cannot be deleted at the start does not hide a refusal', () async {
    headers['cache-control'] = 'no-cache';
    await open();
    await restart();
    File('${folderOf(name).path}/orphan.pdf').writeAsStringSync('%PDF');
    answer = (HttpRequest request) => request.response.statusCode = 403;
    await IOOverrides.runZoned(
      () => expectLater(open(), refusedWith('403')),
      createFile: (String path) => path.endsWith('orphan.pdf')
          ? _SlowlyDeletedFile(Future<File>.error(const FileSystemException('busy')))
          : Zone.root.run(() => File(path)),
    );
    await restart();
    await server.close(force: true);
    await expectLater(open(), throwsA(isA<PdfDocumentException>()));
  });

  test('a list that cannot be read now does not cost the documents', () async {
    await open();
    await restart();
    String index() => '${folderOf(name).path}/index.json';
    await server.close(force: true);
    await Process.run('chmod', <String>['000', index()]);
    await expectLater(open(), throwsA(isA<PdfDocumentException>()));
    await Process.run('chmod', <String>['600', index()]);
    await restart();
    expect(await open(), '%PDF-1.4 first');
  }, skip: Platform.isWindows);

  test('clear reports files that it could not delete, and can be repeated', () async {
    await open();
    await restart();
    final PdfDownloadCache cache = PdfDownloadCache.persistent(name: name);
    await open();
    await Process.run('chmod', <String>['500', folderOf(name).path]);
    await expectLater(cache.clear(), throwsA(isA<FileSystemException>()));
    await Process.run('chmod', <String>['700', folderOf(name).path]);
    await cache.clear();
    expect(savedFiles(), isEmpty);
  }, skip: Platform.isWindows);

  test('no-store is not saved', () async {
    headers['cache-control'] = 'private, no-store';
    await open();
    await restart();
    expect(savedFiles(), isEmpty);
    await open();
    expect(requests, hasLength(2));
  });

  test('other headers mean another document, unless there is a cacheKey', () async {
    await open(headers: <String, String>{'Authorization': 'a'});
    await open(headers: <String, String>{'Authorization': 'b'});
    expect(requests, hasLength(2));
    await open(path: 'a.pdf?signature=1', cacheKey: 'invoice 7');
    await open(path: 'a.pdf?signature=2', cacheKey: 'invoice 7');
    expect(requests, hasLength(3));
  });

  test('nothing secret is written next to the documents', () async {
    await open(path: 'a.pdf?signature=s3cret', headers: <String, String>{'Authorization': 't0ken'});
    await saved();
    final String index = File('${folderOf(name).path}/index.json').readAsStringSync();
    expect(index, isNot(anyOf(contains('s3cret'), contains('t0ken'), contains('a.pdf'))));
  });

  test('the least recently used document goes first', () async {
    await open(maxEntries: 2, path: 'a.pdf');
    await open(maxEntries: 2, path: 'b.pdf');
    await open(maxEntries: 2, path: 'a.pdf');
    await open(maxEntries: 2, path: 'c.pdf');
    await restart();
    expect(savedFiles(), hasLength(2));
    await open(maxEntries: 2, path: 'a.pdf');
    expect(requests, hasLength(3));
    await open(maxEntries: 2, path: 'b.pdf');
    expect(requests, hasLength(4));
  });

  test('clear deletes what earlier runs saved', () async {
    await open();
    await restart();
    await PdfDownloadCache.persistent(name: name).clear();
    expect(savedFiles(), isEmpty);
    await open();
    expect(requests, hasLength(2));
  });

  test('clear waits for open documents and drops running downloads', () async {
    final PdfDownloadCache cache = PdfDownloadCache.persistent(name: name);
    final PdfSource source = PdfSource.network(Uri.parse('$origin/a.pdf'), cache: cache);
    final PdfDocument opened = await PdfDocument.open(source);
    final File file = File(platform.opened.last.filePath!);
    await cache.clear();
    expect(file.existsSync(), isTrue);
    await opened.close();

    final Future<PdfDocument> late = PdfDocument.open(source);
    await cache.clear();
    await (await late).close();
    await saved();
    expect(savedFiles(), isEmpty);
  });

  test('files that no list mentions are removed', () async {
    await open();
    await restart();
    File('${folderOf(name).path}/orphan.pdf').writeAsStringSync('%PDF');
    await open();
    expect(savedFiles(), hasLength(1));
  });

  test('a damaged list starts an empty cache', () async {
    await open();
    await restart();
    File('${folderOf(name).path}/index.json').writeAsStringSync('[{"key": 1}, "x"');
    expect(await open(), '%PDF-1.4 first');
    expect(requests, hasLength(2));
  });

  test('without a cache folder it lasts while the app runs', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _paths,
      (MethodCall call) async => throw PlatformException(code: 'none'),
    );
    await open();
    await open();
    expect(requests, hasLength(1));
    await expectLater(
      PdfDownloadCache.persistent(name: name).clear(),
      throwsA(isA<PlatformException>()),
      reason: 'files of earlier runs may still be there',
    );
  });

  testWidgets('a view that closes while the cache opens starts no download', (
    WidgetTester tester,
  ) async {
    Widget view(String cache) => Directionality(
      textDirection: TextDirection.ltr,
      child: PDFView(
        key: ValueKey<String>(cache),
        source: PdfSource.network(
          Uri.parse('$origin/a.pdf'),
          cache: PdfDownloadCache.persistent(name: cache),
        ),
      ),
    );
    Future<void> settle() async {
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    await tester.pumpWidget(view('closed early'));
    await tester.pumpWidget(const SizedBox());
    await settle();
    expect(requests, isEmpty);

    await tester.pumpWidget(view('kept open'));
    await settle();
    expect(requests, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await settle();
  });

  test('caches with the same name are equal, so a rebuild keeps the document', () {
    expect(PdfDownloadCache.persistent(name: 'a'), PdfDownloadCache.persistent(name: 'a'));
    expect(PdfDownloadCache.persistent(name: 'a'), isNot(PdfDownloadCache.persistent(name: 'b')));
    expect(PdfDownloadCache(), isNot(PdfDownloadCache()));
  });
}
