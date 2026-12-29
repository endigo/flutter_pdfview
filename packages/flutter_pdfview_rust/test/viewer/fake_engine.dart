import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfOutlineEntry;
import 'package:flutter_pdfview_rust/src/engine/engine.dart';

/// Width and height of a character of [layOutText], in points.
const double charWidth = 10;
const double charHeight = 12;

/// Lays [text] out from (20, 20), one line every 20 points.
PdfTextPage layOutText(String text) {
  final List<Rect> boxes = <Rect>[];
  int column = 0;
  int line = 0;
  for (int i = 0; i < text.length; i++) {
    if (text[i] == '\n') {
      boxes.add(Rect.zero);
      column = 0;
      line++;
      continue;
    }
    boxes.add(
      text[i] == ' '
          ? Rect.zero
          : Rect.fromLTWH(20 + column * charWidth, 20 + line * 20, charWidth, charHeight),
    );
    column++;
  }
  return PdfTextPage(text: text, boxes: boxes);
}

/// The center of character [column] of [line], as laid out by [layOutText].
Offset charCenter(int column, {int line = 0}) =>
    Offset(20 + (column + 0.5) * charWidth, 20 + line * 20 + charHeight / 2);

class FakeEngine implements PdfEngine {
  FakeEngine({
    List<ui.Size>? pageSizes,
    this.texts = const <int, String>{},
    this.links = const <int, List<PdfPageLink>>{},
    this.outline = const <PdfOutlineEntry>[],
    this.password,
    this.openError,
  }) : pageSizes = pageSizes ?? List<ui.Size>.filled(5, const ui.Size(400, 600));

  final List<ui.Size> pageSizes;
  final Map<int, String> texts;
  final Map<int, List<PdfPageLink>> links;
  final List<PdfOutlineEntry> outline;
  final String? password;
  Exception? openError;

  /// When set, opening waits for it.
  Completer<void>? openGate;

  /// When set, every render waits for it.
  Completer<void>? renderGate;

  /// When set, reading the text of a page waits for it.
  Completer<void>? textGate;

  /// The scripts that documents need a supplied font for.
  int missingFonts = 0;

  /// The scripts of the fonts that were added.
  final List<int> addedFonts = <int>[];

  /// Pages that cannot be drawn.
  final Set<int> brokenPages = <int>{};
  PdfEngineError brokenPageError = PdfEngineError.internal;
  int? maxRenderPixels;

  final List<String?> openedWith = <String?>[];
  final List<FakeDocument> documents = <FakeDocument>[];

  FakeDocument get document => documents.last;

  @override
  Future<PdfEngineDocument> open(Uint8List bytes, {String? password}) async {
    openedWith.add(password);
    await openGate?.future;
    if (openError case final Exception error) throw error;
    if (this.password != null && password != this.password) {
      throw PdfEngineException(
        password == null ? PdfEngineError.passwordMissing : PdfEngineError.passwordIncorrect,
      );
    }
    final FakeDocument document = FakeDocument(this);
    documents.add(document);
    return document;
  }
}

class FakeDocument implements PdfFontDocument {
  FakeDocument(this.engine);

  final FakeEngine engine;
  final List<FakeRenderTask> tasks = <FakeRenderTask>[];
  final List<int> textRequests = <int>[];
  bool closed = false;
  int fontRefreshes = 0;

  @override
  late int missingFonts = engine.missingFonts;

  @override
  Future<void> addFont(Uint8List font, int scripts) async {
    if (font.isEmpty) throw const PdfEngineException(PdfEngineError.invalid);
    engine.addedFonts.add(scripts);
  }

  @override
  Future<void> refreshFonts() async {
    if (closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    fontRefreshes++;
    for (final int scripts in engine.addedFonts) {
      missingFonts &= ~scripts;
    }
  }

  @override
  List<ui.Size> get pageSizes => engine.pageSizes;

  @override
  PdfRenderTask render(PdfRenderRequest request) {
    if (closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    final FakeRenderTask task = FakeRenderTask(this, request);
    tasks.add(task);
    return task;
  }

  @override
  Future<PdfTextPage> pageText(int pageIndex) async {
    if (closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    textRequests.add(pageIndex);
    await engine.textGate?.future;
    return layOutText(engine.texts[pageIndex] ?? '');
  }

  @override
  Future<List<PdfPageLink>> pageLinks(int pageIndex) async {
    if (closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    return engine.links[pageIndex] ?? const <PdfPageLink>[];
  }

  @override
  Future<List<PdfOutlineEntry>> outline() async {
    if (closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    return engine.outline;
  }

  @override
  Future<void> close() async => closed = true;
}

class FakeRenderTask implements PdfUploadTask {
  FakeRenderTask(this.document, this.request);

  final FakeDocument document;
  final PdfRenderRequest request;
  bool cancelled = false;
  bool promoted = false;
  bool uploading = false;
  int releases = 0;

  @override
  Future<Uint8List?> takePixels() {
    uploading = true;
    return pixels;
  }

  @override
  void releasePixels() {
    assert(uploading);
    uploading = false;
    releases++;
  }

  @override
  void promote() => promoted = true;

  @override
  late final Future<Uint8List?> pixels = _render();

  Future<Uint8List?> _render() async {
    await document.engine.renderGate?.future;
    if (cancelled) return null;
    if (document.closed) throw const PdfEngineException(PdfEngineError.invalidArgument, 'closed');
    final int? limit = document.engine.maxRenderPixels;
    if (document.engine.brokenPages.contains(request.pageIndex) ||
        (limit != null && request.width * request.height > limit)) {
      throw PdfEngineException(document.engine.brokenPageError, 'broken page');
    }
    return Uint8List(request.width * request.height * 4);
  }

  @override
  void cancel() => cancelled = true;
}

/// Stands in for image decoding, which needs real time, and records images.
class FakeDecoder {
  final List<ui.Image> images = <ui.Image>[];

  /// When set, decoding waits for it.
  Completer<void>? gate;

  /// Thrown instead of returning an image.
  Object? error;

  /// Whether images get their real size, which takes time and memory.
  bool realSize = false;

  Future<ui.Image> call(Uint8List pixels, int width, int height) async {
    await gate?.future;
    if (error case final Object error) throw error;
    final ui.Image image = realSize ? solidImage(width, height) : solidImage(2, 2);
    images.add(image);
    return image;
  }

  int get alive => images.where((ui.Image image) => !image.debugDisposed).length;
}

ui.Image solidImage(int width, int height) {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xFF00FF00), BlendMode.src);
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}
