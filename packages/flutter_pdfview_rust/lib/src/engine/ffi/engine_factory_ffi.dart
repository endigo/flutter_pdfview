import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:ffi/ffi.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfOutlineEntry;

import '../../viewer/platform/platform_files_io.dart';
import '../engine.dart';
import '../work_queue.dart';
import 'idle_release.dart';
import 'jobs.dart';
import 'library.dart';
import 'worker_pool.dart';

/// Creates the engine for this platform. Cheap: loading happens on first open.
PdfEngine createPdfEngine() => const _FfiEngine();

/// Shared by every document, so many open views do not multiply isolates.
/// One core is left for the UI.
final WorkerPool _pool = WorkerPool((Platform.numberOfProcessors - 1).clamp(1, 4));

final IdleRelease? _idle = Platform.isAndroid ? IdleRelease(const AndroidPurge()) : null;

Future<T> _whileBusy<T>(Future<T> Function() work, {bool droppedCache = false}) async {
  _idle?.begin();
  try {
    return await work();
  } finally {
    _idle?.end(droppedCache: droppedCache);
  }
}

final class _FfiEngine implements PdfFileEngine {
  const _FfiEngine();

  @override
  Future<PdfEngineDocument> open(Uint8List bytes, {String? password}) async {
    if (bytes.length > maxDocumentMiB << 20) throw documentTooLarge;
    if (bytes.isEmpty) throw const PdfEngineException(PdfEngineError.invalid);
    checkLibrary();
    return _withShared(
      bytes,
      (int address) => _open(OpenJob.buffer(address, bytes.length, password, offeredFonts)),
    );
  }

  @override
  Future<PdfFileSnapshot> snapshotFile(String path) => _whileBusy(
    () => withDocumentPath(path, (String local, bool temporary) async {
      final int? handle = await _pool
          .submit(SnapshotJob(local, temporary: temporary), priority: WorkPriority.urgent)
          .result;
      return _FfiSnapshot(handle!);
    }),
  );

  @override
  Future<PdfEngineDocument> openFile(String path, {String? password}) async {
    final PdfFileSnapshot snapshot = await snapshotFile(path);
    try {
      return await snapshot.open(password: password);
    } finally {
      await snapshot.close();
    }
  }
}

/// Copies [bytes] into memory that the engine can keep.
Future<T> _withShared<T>(Uint8List bytes, Future<T> Function(int address) use) async {
  final Pointer<Uint8> data = fpvAlloc(bytes.length);
  if (data == nullptr) {
    throw const PdfEngineException(PdfEngineError.internal, 'Cannot allocate PDF buffer.');
  }
  try {
    data.asTypedList(bytes.length).setAll(0, bytes);
    return await use(data.address);
  } finally {
    fpvFree(data, bytes.length);
  }
}

Future<PdfEngineDocument> _open(OpenJob job) => _whileBusy(() async {
  final OpenedDocument? opened = await _pool.submit(job, priority: WorkPriority.urgent).result;
  return _FfiDocument(opened!);
});

final class _FfiSnapshot implements PdfFileSnapshot {
  const _FfiSnapshot(this._handle);

  final int _handle;

  @override
  Future<PdfEngineDocument> open({String? password}) =>
      _open(OpenJob.snapshot(_handle, password, offeredFonts));

  @override
  Future<void> close() async {
    await _pool.submit(CloseJob(_handle), priority: WorkPriority.urgent).result;
  }
}

final class _FfiDocument implements PdfFontDocument, PdfRenderCache, PdfViewActivity {
  _FfiDocument(OpenedDocument opened)
    : _handle = opened.handle,
      pageSizes = List<Size>.unmodifiable(opened.pageSizes),
      missingFonts = opened.missingFonts;

  final int _handle;

  /// Set by [close]. The engine keeps a closed document alive until the calls
  /// already running on it return, so close never waits for them.
  Future<void>? _closing;

  /// Queued and running work, so that [close] can drop what has not started.
  final Set<WorkerTask<Object?>> _tasks = <WorkerTask<Object?>>{};
  int _renders = 0;
  int _trimmed = 0;

  @override
  void deferIdleWork() => _idle?.defer();

  @override
  final List<Size> pageSizes;

  @override
  int missingFonts;

  static const PdfEngineException _closed = PdfEngineException(
    PdfEngineError.invalidArgument,
    'The document is closed.',
  );

  WorkerTask<T> _submit<T>(WorkerJob<T> job, {WorkPriority priority = WorkPriority.normal}) {
    final WorkerTask<T> task = _pool.submit(job, priority: priority);
    _tasks.add(task);
    unawaited(
      task.result.then<void>((_) {}, onError: (_) {}).whenComplete(() => _tasks.remove(task)),
    );
    return task;
  }

  Future<T> _query<T extends Object>(WorkerJob<T> job) async {
    if (_closing != null) {
      throw _closed;
    }
    return await _submit(job).result ?? (throw _closed);
  }

  @override
  PdfRenderTask render(PdfRenderRequest request) =>
      _closing != null ? const _ClosedRenderTask() : _FfiRenderTask(this, request);

  @override
  Future<PdfTextPage> pageText(int pageIndex) => _query(TextJob(_handle, pageIndex));

  @override
  Future<List<PdfPageLink>> pageLinks(int pageIndex) => _query(LinksJob(_handle, pageIndex));

  @override
  Future<List<PdfOutlineEntry>> outline() => _query(OutlineJob(_handle));

  @override
  Future<void> addFont(Uint8List font, int scripts) => _withShared(
    font,
    (int address) => _pool.submit(AddFontJob(address, font.length, scripts)).result,
  );

  @override
  Future<void> refreshFonts() async => missingFonts = await _query(RefreshFontsJob(_handle));

  @override
  Future<void> trimMemory() async {
    if (_closing == null) {
      final hasCache = _trimmed != _renders;
      _trimmed = _renders;
      await _whileBusy(
        () => _submit(TrimMemoryJob(_handle), priority: WorkPriority.urgent).result,
        droppedCache: hasCache,
      );
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    for (final WorkerTask<Object?> task in _tasks.toList()) {
      task.cancel();
    }
    await _whileBusy(
      () => _pool.submit(CloseJob(_handle), priority: WorkPriority.urgent).result,
      droppedCache: true,
    );
  }
}

final class _FfiRenderTask implements PdfUploadTask {
  _FfiRenderTask(_FfiDocument document, PdfRenderRequest request)
    : _task = document._submit(
        RenderJob(document._handle, request, document._renders++),
        priority: request.background ? WorkPriority.background : WorkPriority.urgent,
      ) {
    _idle?.begin();
    _pixels = _receive(request);
  }

  Future<Uint8List?> _receive(PdfRenderRequest request) async {
    int freed = 0;
    try {
      final int? address = await _task.result;
      if (address == null) {
        return null;
      }
      final Pointer<Uint8> pixels = Pointer<Uint8>.fromAddress(address);
      final length = request.width * request.height * 4;
      if (_cancelled) {
        malloc.free(pixels);
        freed = length;
        return null;
      }
      if (_forUpload == true) {
        _length = length;
        _allocation = pixels;
        return pixels.asTypedList(length);
      }
      return pixels.asTypedList(length, finalizer: malloc.nativeFree);
    } finally {
      if (_allocation == null) _idle?.end(bytes: freed);
    }
  }

  final WorkerTask<int> _task;
  late final Future<Uint8List?> _pixels;
  Pointer<Uint8>? _allocation;
  late final int _length;
  bool? _forUpload;
  bool _cancelled = false;

  @override
  Future<Uint8List?> get pixels {
    if (_forUpload == true) throw StateError('Pixels already taken for upload.');
    _forUpload = false;
    return _pixels;
  }

  @override
  Future<Uint8List?> takePixels() {
    if (_forUpload != null) throw StateError('Pixels already requested.');
    _forUpload = true;
    return _pixels;
  }

  @override
  void releasePixels() {
    if (_allocation case final allocation?) {
      _allocation = null;
      malloc.free(allocation);
      _idle?.end(bytes: _length);
    }
  }

  @override
  void promote() => _task.promote();

  @override
  void cancel() {
    _cancelled = true;
    _task.cancel();
  }
}

final class _ClosedRenderTask implements PdfRenderTask {
  const _ClosedRenderTask();

  @override
  Future<Uint8List?> get pixels => Future<Uint8List?>.error(_FfiDocument._closed);

  @override
  void promote() {}

  @override
  void cancel() {}
}
