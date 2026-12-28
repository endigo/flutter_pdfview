@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

final Uint8List _document = Uint8List.fromList(
  List<int>.generate(700000, (int i) => i * 7 ~/ 3 % 251),
);

class _Partial implements PdfPartialDocument {
  _Partial(this.file, this.page);

  final PdfPartialFile file;
  final int page;
  String? completed;
  bool closed = false;

  @override
  void complete(String filePath) => completed = filePath;

  @override
  Future<void> close() async => closed = true;
}

class _Platform extends FlutterPdfViewPlatform implements PdfPartialDocumentPlatform {
  final List<_Partial> opened = <_Partial>[];

  /// Whether documents have to be complete.
  bool refuses = false;

  @override
  Future<PdfPartialDocument?> openPartialDocument(PdfPartialFile file, {required int page}) async {
    opened.add(_Partial(file, page));
    return refuses ? null : opened.last;
  }

  @override
  Widget buildView({
    Key? key,
    required PdfViewCreationParams creationParams,
    required PdfViewCallbacks callbacks,
    required void Function(PdfViewPlatformController controller) onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    TextDirection layoutDirection = TextDirection.ltr,
  }) => _View(key: key, params: creationParams);
}

/// Like a real viewer, it only looks at its first parameters.
class _View extends StatefulWidget {
  const _View({super.key, required this.params});

  final PdfViewCreationParams params;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  late final String _text = widget.params.partialDocument != null ? 'partial' : 'complete';

  @override
  Widget build(BuildContext context) => Text(_text);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Platform platform;
  late HttpServer server;
  late List<String> ranges;
  late Completer<void> rest;
  late String partVersion;
  late bool sendsParts;
  late bool breaks;
  late bool stalls;
  late bool isDoubled;
  late String? version;
  final List<Object> errors = <Object>[];

  Future<void> answer(HttpRequest request) async {
    final HttpResponse response = request.response;
    final String? range = request.headers.value('range');
    if (range != null) ranges.add(range);
    if (range != null && stalls) return;
    if (range != null && sendsParts) {
      final RegExpMatch match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
      final int start = int.parse(match[1]!);
      final int end = int.parse(match[2]!) + 1;
      response
        ..statusCode = 206
        ..headers.set('etag', partVersion)
        ..headers.set('content-range', 'bytes $start-${end - 1}/${_document.length}')
        ..contentLength = end - start
        ..add(_document.sublist(start, end));
      return response.close();
    }
    if (version case final String version) response.headers.set('etag', version);
    if (isDoubled) {
      response.headers
        ..noFolding('last-modified')
        ..add('last-modified', 'Sun, 27 Dec 2026 08:00:00 GMT')
        ..add('last-modified', 'Sun, 27 Dec 2026 09:00:00 GMT');
    }
    response
      ..contentLength = _document.length
      ..bufferOutput = false;
    try {
      response.add(_document.sublist(0, 1000));
      await response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      response.add(_document.sublist(1000, 2000));
      await response.flush();
      await rest.future;
      // Too few bytes, so this ends the connection.
      if (breaks) return await response.close();
      response.add(_document.sublist(2000));
      await response.close();
    } on Exception {
      // The viewer went away.
    }
  }

  setUp(() async {
    HttpOverrides.global = null;
    final FlutterPdfViewPlatform before = FlutterPdfViewPlatform.instance;
    FlutterPdfViewPlatform.instance = platform = _Platform();
    addTearDown(() => FlutterPdfViewPlatform.instance = before);
    ranges = <String>[];
    errors.clear();
    rest = Completer<void>();
    partVersion = '"1"';
    sendsParts = true;
    breaks = stalls = isDoubled = false;
    version = '"1"';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest request) => unawaited(answer(request)));
  });

  tearDown(() async {
    if (!rest.isCompleted) rest.complete();
    await server.close(force: true);
  });

  Future<void> wait(WidgetTester tester, bool Function() condition) async {
    for (int i = 0; i < 300 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(condition(), isTrue);
  }

  Future<void> show(WidgetTester tester, {bool progressive = true}) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: PDFView(
        source: PdfSource.network(
          Uri.parse('http://127.0.0.1:${server.port}/a.pdf'),
          progressive: progressive,
        ),
        defaultPage: 3,
        placeholder: const Text('loading'),
        errorBuilder: (_, _, VoidCallback retry) =>
            GestureDetector(onTap: retry, child: const Text('failed')),
        onError: (dynamic error) => errors.add(error as Object),
      ),
    ),
  );

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  testWidgets('shows a slow download before it is complete', (WidgetTester tester) async {
    await show(tester);
    expect(shows('loading'), isTrue);
    await wait(tester, () => shows('partial'));
    final _Partial partial = platform.opened.single;
    expect(partial.page, 3);
    expect(partial.file.length, _document.length);
    expect(
      await tester.runAsync(() => partial.file.read(500000, 500010)),
      _document.sublist(500000, 500010),
    );
    expect(ranges, <String>['bytes=500000-500009']);
    expect(await tester.runAsync(() => partial.file.read(10, 50)), _document.sublist(10, 50));
    expect(ranges, hasLength(1), reason: 'these bytes were already downloaded');

    rest.complete();
    await wait(tester, () => partial.completed != null);
    expect(await tester.runAsync(File(partial.completed!).readAsBytes), _document);
    await tester.pump();
    expect(shows('partial'), isTrue, reason: 'the viewer stays');
    expect(partial.closed, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(partial.closed, isTrue);
  });

  testWidgets('is only for sources that ask for it', (WidgetTester tester) async {
    await show(tester, progressive: false);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 700)));
    expect(platform.opened, isEmpty);
    rest.complete();
    await wait(tester, () => shows('complete'));
    expect(ranges, isEmpty);
  });

  testWidgets('waits for a document that has to be complete', (WidgetTester tester) async {
    platform.refuses = true;
    await show(tester);
    await wait(tester, () => platform.opened.isNotEmpty);
    expect(shows('loading'), isTrue);
    rest.complete();
    await wait(tester, () => shows('complete'));
  });

  testWidgets('does not mix versions of the document', (WidgetTester tester) async {
    partVersion = '"2"';
    await show(tester);
    await wait(tester, () => platform.opened.isNotEmpty);
    final PdfPartialFile file = platform.opened.single.file;
    for (int i = 0; i < 2; i++) {
      await tester.runAsync(
        () => expectLater(file.read(500000, 500010), throwsA(isA<HttpException>())),
      );
    }
    expect(ranges, hasLength(1), reason: 'the server is not asked again');
  });

  for (final String? unclear in <String?>[null, 'W/"1"']) {
    testWidgets('waits if the versions of a document look the same: $unclear', (
      WidgetTester tester,
    ) async {
      version = unclear;
      await show(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 700)));
      expect(platform.opened, isEmpty);
      rest.complete();
      await wait(tester, () => shows('complete'));
    });
  }

  testWidgets('accepts headers that are there twice', (WidgetTester tester) async {
    isDoubled = true;
    version = null;
    await show(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 700)));
    expect(platform.opened, isEmpty);
    rest.complete();
    await wait(tester, () => shows('complete'));
  });

  testWidgets('stops waiting for parts once the download is complete', (WidgetTester tester) async {
    stalls = true;
    await show(tester);
    await wait(tester, () => platform.opened.isNotEmpty);
    Object? failure;
    unawaited(
      platform.opened.single.file
          .read(500000, 500010)
          .then<void>((_) {}, onError: (Object error) => failure = error),
    );
    await wait(tester, () => ranges.isNotEmpty);
    expect(failure, isNull);
    rest.complete();
    await wait(tester, () => failure != null);
  });

  testWidgets('gives up on a server that sends everything', (WidgetTester tester) async {
    await show(tester);
    await wait(tester, () => platform.opened.isNotEmpty);
    sendsParts = false;
    final PdfPartialFile file = platform.opened.single.file;
    await tester.runAsync(
      () => expectLater(file.read(500000, 500010), throwsA(isA<HttpException>())),
    );
    rest.complete();
    await wait(tester, () => platform.opened.single.completed != null);
  });

  testWidgets('a failed download takes the pages away, and can be retried', (
    WidgetTester tester,
  ) async {
    breaks = true;
    await show(tester);
    await wait(tester, () => shows('partial'));
    rest.complete();
    await wait(tester, () => shows('failed'));
    expect(errors, hasLength(1));
    expect(platform.opened.single.closed, isTrue);

    breaks = false;
    await tester.tap(find.text('failed'));
    await wait(tester, () => shows('partial') || shows('complete'));
  });

  testWidgets('leaving stops the download', (WidgetTester tester) async {
    await show(tester);
    await wait(tester, () => shows('partial'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(platform.opened.single.closed, isTrue);
    expect(errors, isEmpty);
  });

  test('is part of the identity of a source', () {
    final Uri url = Uri.parse('https://example.com/a.pdf');
    expect(PdfSource.network(url, progressive: true), isNot(PdfSource.network(url)));
    expect(PdfSource.network(url, progressive: true), PdfSource.network(url, progressive: true));
  });
}
