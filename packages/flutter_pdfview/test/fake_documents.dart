import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

/// A platform that opens documents without reading anything.
class FakePlatform extends FlutterPdfViewPlatform {
  FakePlatform({this.pageSizes = const <Size>[Size(400, 600)], this.supported = true});

  /// Makes a new instance the platform of the running test.
  factory FakePlatform.install({
    List<Size> pageSizes = const <Size>[Size(400, 600)],
    bool supported = true,
  }) {
    final FlutterPdfViewPlatform previous = FlutterPdfViewPlatform.instance;
    addTearDown(() => FlutterPdfViewPlatform.instance = previous);
    final FakePlatform platform = FakePlatform(pageSizes: pageSizes, supported: supported);
    FlutterPdfViewPlatform.instance = platform;
    return platform;
  }

  final List<Size> pageSizes;
  final bool supported;
  PdfDocumentException? openError;
  final List<PdfDocumentParams> opened = <PdfDocumentParams>[];
  final List<FakeDocument> documents = <FakeDocument>[];

  List<FakeRender> get renders => documents.last.renders;

  @override
  Widget buildView({
    Key? key,
    required PdfViewCreationParams creationParams,
    required PdfViewCallbacks callbacks,
    required void Function(PdfViewPlatformController controller) onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    TextDirection layoutDirection = TextDirection.ltr,
  }) => SizedBox(key: key);

  @override
  Future<bool> isDocumentSupported() async => supported;

  /// The text of every page, or null for an engine that cannot read text.
  PdfTextPage? text;

  @override
  Future<PdfPlatformDocument> openDocument(PdfDocumentParams params) async {
    opened.add(params);
    if (openError case final PdfDocumentException error) throw error;
    final FakeDocument document = switch (text) {
      null => FakeDocument(pageSizes),
      final PdfTextPage text => FakeTextDocument(pageSizes, text),
    };
    documents.add(document);
    return document;
  }
}

class FakeDocument extends PdfPlatformDocument {
  FakeDocument(this.pageSizes);

  @override
  final List<Size> pageSizes;
  final List<FakeRender> renders = <FakeRender>[];
  bool closed = false;

  Iterable<FakeRender> get pending => renders.where((FakeRender render) => !render.isDone);

  @override
  PdfPlatformRender render(PdfPageRenderParams params) {
    final FakeRender render = FakeRender(params);
    renders.add(render);
    return render;
  }

  @override
  Future<void> close() async => closed = true;
}

class FakeTextDocument extends FakeDocument implements PdfTextPlatformDocument {
  FakeTextDocument(super.pageSizes, this.text);

  final PdfTextPage text;
  final List<int> textRequests = <int>[];

  @override
  Future<PdfTextPage> pageText(int pageIndex) async {
    textRequests.add(pageIndex);
    return text;
  }
}

/// A render that waits for the test to finish it.
class FakeRender extends PdfPlatformRender {
  FakeRender(this.params);

  final bool startedDuringFrame =
      SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks;
  final PdfPageRenderParams params;
  final Completer<Uint8List?> _pixels = Completer<Uint8List?>();
  bool cancelled = false;

  bool get isDone => _pixels.isCompleted;

  /// Fills the region with [color].
  void finish([Color color = const Color(0xFF336699)]) {
    final Uint32List pixels = Uint32List(params.width * params.height);
    final Uint8List rgba = pixels.buffer.asUint8List();
    rgba.setAll(0, <int>[
      for (final double channel in <double>[color.r, color.g, color.b, color.a])
        (channel * 255).round(),
    ]);
    pixels.fillRange(1, pixels.length, pixels.first);
    _pixels.complete(rgba);
  }

  void finishWith(Uint8List pixels) => _pixels.complete(pixels);

  void fail(Object error) => _pixels.completeError(error);

  @override
  Future<Uint8List?> get pixels => _pixels.future;

  @override
  void cancel() {
    cancelled = true;
    if (!isDone) _pixels.complete(null);
  }
}

/// Counts images. Zero once every image and its clones are disposed.
class LiveImages {
  LiveImages() {
    ui.Image.onCreate = (_) => count++;
    ui.Image.onDispose = (_) => count--;
    addTearDown(() {
      ui.Image.onCreate = null;
      ui.Image.onDispose = null;
    });
  }

  int count = 0;
}

Matcher failsWith(PdfDocumentError error) => throwsA(
  isA<PdfDocumentException>().having((PdfDocumentException e) => e.error, 'error', error),
);
