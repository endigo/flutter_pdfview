import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' show Size;
import 'dart:ui_web' as ui_web;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfOutlineEntry;
import 'package:web/web.dart' as web;

import '../engine.dart';
import '../outline_codec.dart';
import '../work_queue.dart';
import 'abi_codec.dart';
import 'buffer.dart';

// Independent of the wasm ABI. Must match WORKER_PROTOCOL_VERSION in pdf_worker.js.
const int _workerProtocolVersion = 1;
const int _fpvRenderDark = 1;

const String _packageAssetKeyPrefix = 'packages/flutter_pdfview_rust/src/engine/web/assets/';
const String _workerFileName = 'pdf_worker.js';
const String _wasmFileName = 'flutter_pdfview_engine.wasm';

/// Web implementation of [PdfEngine] backed by the Rust WebAssembly engine
/// running in a dedicated Web Worker.
///
/// Works in both dart2js and `flutter build web --wasm`, under non-root
/// `<base href>` values, and without COOP/COEP headers (`SharedArrayBuffer` is
/// not used).
///
/// ## Strict Content-Security-Policy (CSP)
///
/// Deployments with a strict CSP need:
/// - `worker-src 'self'` (or `script-src 'self'` if `worker-src` is omitted)
///   to load `pdf_worker.js` as a dedicated Web Worker from the app origin.
///   No `blob:` URL is used when `pdf_worker.js` is same-origin and carries a
///   compatible `Cross-Origin-Embedder-Policy` header (if COEP is enabled).
///   If COEP is enabled on the HTML document but omitted on `.js` responses,
///   or if `assetBase` points to another origin, the engine falls back to a
///   same-origin `blob:` worker, which requires `worker-src 'self' blob:`.
/// - `script-src 'self' 'wasm-unsafe-eval'` to allow compiling and
///   instantiating the WebAssembly module (`'unsafe-eval'` and `'unsafe-inline'`
///   are not required).
/// - `connect-src 'self'` (or the configured `assetBase` origin) so the worker
///   can fetch `flutter_pdfview_engine.wasm`.
final class WebPdfEngine implements PdfBufferEngine {
  /// Creates a web PDF engine. Worker startup is deferred until the first
  /// [open] call.
  ///
  /// [workerUrl] and [wasmUrlProvider] are exposed for tests (for example, to
  /// exercise missing-wasm diagnostics or WebAssembly trap recovery).
  WebPdfEngine({
    @visibleForTesting String? workerUrl,
    @visibleForTesting String? Function()? wasmUrlProvider,
  }) : _explicitWorkerUrl = workerUrl,
       _wasmUrlFactory = wasmUrlProvider;

  final String? _explicitWorkerUrl;
  final String? Function()? _wasmUrlFactory;

  String? _resolvedWorkerUrl;
  String? _resolvedWasmUrl;

  web.Worker? _worker;
  Future<void>? _initFuture;
  int _generation = 0;
  int _nextRequestId = 1;
  bool _disposed = false;
  bool _canReturnInput = false;

  final _queue = WorkQueue<_QueuedOp>();
  _QueuedOp? _inFlight;

  @override
  PdfFileSnapshot snapshotBytes(Uint8List bytes) => _WebSnapshot(this, bytes);

  @override
  Future<PdfEngineDocument> open(Uint8List bytes, {String? password}) => _open(bytes, password);

  Future<PdfEngineDocument> _open(
    Uint8List bytes,
    String? password, [
    _WebSnapshot? snapshot,
  ]) async {
    if (_disposed) {
      throw const PdfEngineException(PdfEngineError.unavailable, 'Engine has been disposed.');
    }
    // Above the engine's MAX_BYTES, fpv_alloc returns null just as for an
    // out-of-memory failure, which would restart the worker for every document.
    if (bytes.length > 512 * 1024 * 1024) {
      throw const PdfEngineException(PdfEngineError.invalidArgument, 'PDF exceeds 512 MiB.');
    }
    await _ensureWorkerReady();
    final generation = _generation;

    // A private snapshot can lend its entire buffer to a compatible worker.
    // Other users keep their bytes, including any surrounding a subview.
    final lend =
        snapshot != null &&
        _canReturnInput &&
        bytes.offsetInBytes == 0 &&
        bytes.lengthInBytes == bytes.buffer.lengthInBytes;
    final buffer = (lend ? bytes : Uint8List.fromList(bytes)).buffer.toJS;

    final reply = await _enqueue(
      generation: generation,
      docHandle: null,
      priority: WorkPriority.urgent,
      buildMessage: (id) {
        if (lend) snapshot.bytes = null;
        return _WorkerRequest.open(
          id: id,
          type: 'open',
          data: buffer,
          returnInput: lend,
          password: password,
          fonts: offeredFonts,
        );
      },
      transfer: <JSAny>[buffer],
    );

    if (lend) {
      snapshot.bytes = reply.openBuffer!.toDart.asUint8List();
    }
    if (!reply.ok) throw _replyToException(reply);
    final handle = reply.doc;
    final sizesBuffer = reply.pageSizes;
    if (handle == null || sizesBuffer == null) {
      throw const PdfEngineException(
        PdfEngineError.internal,
        'Malformed open response from PDF worker.',
      );
    }

    final floats = sizesBuffer.toDart.asFloat32List();
    final pageCount = floats.length ~/ 2;
    final pageSizes = List<Size>.generate(
      pageCount,
      (i) => Size(floats[i * 2], floats[i * 2 + 1]),
      growable: false,
    );

    return _WebPdfDocument(
      this,
      generation,
      handle,
      List<Size>.unmodifiable(pageSizes),
      missingFonts: reply.missingFonts,
    );
  }

  /// Terminates the active worker and fails any pending work.
  @visibleForTesting
  void dispose() {
    _disposed = true;
    _resetWorker(const PdfEngineException(PdfEngineError.unavailable, 'PDF engine was disposed.'));
  }

  Future<void> _ensureWorkerReady() {
    final existing = _initFuture;
    if (existing != null) {
      return existing;
    }
    late final Future<void> future;
    future = _startWorker().catchError((Object error, StackTrace stackTrace) {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
      Error.throwWithStackTrace(error, stackTrace);
    });
    _initFuture = future;
    return future;
  }

  Future<void> _startWorker() async {
    final (workerUrl, wasmUrl) = await _resolveAssetUrls();
    try {
      await _bootWorker(workerUrl, wasmUrl);
    } on _WorkerScriptBlockedException catch (blocked) {
      if (!workerUrl.startsWith('http')) {
        throw blocked.asEngineException();
      }
      // If the page is cross-origin isolated (e.g., Skwasm / `flutter test --wasm`)
      // and the server omitted `Cross-Origin-Embedder-Policy` on `.js` assets, or
      // if `assetBase` is cross-origin, direct `new Worker(workerUrl)` is blocked
      // by the browser. Retry via a same-origin Blob URL created from the fetched
      // worker source, which inherits the document's COEP policy.
      final scriptText = await _fetchScriptText(workerUrl);
      if (scriptText == null) {
        throw blocked.asEngineException();
      }
      final blob = web.Blob(
        <JSAny>[scriptText.toJS].toJS,
        web.BlobPropertyBag(type: 'text/javascript'),
      );
      final blobUrl = web.URL.createObjectURL(blob);
      try {
        await _bootWorker(blobUrl, wasmUrl);
      } on _WorkerScriptBlockedException catch (retryBlocked) {
        throw retryBlocked.asEngineException();
      } finally {
        web.URL.revokeObjectURL(blobUrl);
      }
    }
  }

  Future<String?> _fetchScriptText(String url) async {
    try {
      final response = await web.window.fetch(url.toJS).toDart;
      if (!response.ok) {
        return null;
      }
      final contentType = (response.headers.get('content-type') ?? '').toLowerCase();
      if (contentType.contains('text/html')) {
        return null;
      }
      return (await response.text().toDart).toDart;
    } on Object {
      return null;
    }
  }

  Future<void> _bootWorker(String workerUrl, String wasmUrl) async {
    late final web.Worker worker;
    try {
      worker = web.Worker(workerUrl.toJS);
    } on Object catch (e) {
      throw _WorkerScriptBlockedException('Failed to create PDF Web Worker from $workerUrl: $e');
    }

    final initCompleter = Completer<void>();
    final initId = _nextRequestId++;
    final myGeneration = _generation;

    worker.onmessage = ((web.MessageEvent event) {
      if (_worker != worker || myGeneration != _generation) {
        return;
      }
      final data = event.data;
      if (data == null) {
        return;
      }
      final reply = data as _WorkerReply;
      if (!initCompleter.isCompleted && reply.id == initId) {
        if (!reply.ok) {
          _clearFailedStart(worker);
          initCompleter.completeError(_replyToException(reply));
        } else if (reply.protocolVersion != _workerProtocolVersion) {
          _clearFailedStart(worker);
          initCompleter.completeError(
            PdfEngineException(
              PdfEngineError.unavailable,
              'PDF worker protocol version mismatch. Expected $_workerProtocolVersion, '
              'received ${reply.protocolVersion ?? "no version"}. '
              'Refresh the cached pdf_worker.js and deploy it with the matching app.',
            ),
          );
        } else {
          _canReturnInput = reply.returnsInput ?? false;
          initCompleter.complete();
        }
        return;
      }
      _handleWorkerReply(reply);
    }).toJS;

    worker.onerror = ((web.Event event) {
      if (_worker != worker || myGeneration != _generation) {
        return;
      }
      final detail = event.isA<web.ErrorEvent>() ? (event as web.ErrorEvent).message : '';
      final message = detail.isEmpty
          ? 'PDF Web Worker crashed unexpectedly.'
          : 'PDF Web Worker error: $detail';
      if (!initCompleter.isCompleted) {
        _clearFailedStart(worker);
        initCompleter.completeError(_WorkerScriptBlockedException(message));
      } else {
        _handleWorkerTrap(message);
      }
    }).toJS;

    worker.onmessageerror = ((web.Event _) {
      if (_worker != worker || myGeneration != _generation) {
        return;
      }
      const message = 'Failed to deserialize message from PDF Web Worker.';
      if (!initCompleter.isCompleted) {
        _clearFailedStart(worker);
        initCompleter.completeError(const PdfEngineException(PdfEngineError.internal, message));
      } else {
        _handleWorkerTrap(message);
      }
    }).toJS;

    _worker = worker;
    worker.postMessage(_WorkerRequest.init(id: initId, type: 'init', wasmUrl: wasmUrl));

    return initCompleter.future;
  }

  void _clearFailedStart(web.Worker worker) {
    if (_worker == worker) {
      _worker = null;
      _initFuture = null;
    }
    worker.terminate();
  }

  Future<(String workerUrl, String wasmUrl)> _resolveAssetUrls() async {
    final overrideWasm = _wasmUrlFactory?.call();
    if (_explicitWorkerUrl != null && overrideWasm != null) {
      return (_resolveAgainstBase(_explicitWorkerUrl), _resolveAgainstBase(overrideWasm));
    }

    if (_resolvedWorkerUrl == null || _resolvedWasmUrl == null) {
      // In Flutter web apps (`flutter build web` / `flutter run -d chrome`),
      // package assets live under `assetManager.getAssetUrl(...)` (resolved
      // against `<base href>`). In `flutter test --platform chrome`, Flutter's
      // test server does not serve `assets/` but serves `lib/` files directly
      // under `/packages/<pkg>/...`.
      final candidateDirs = <(String worker, String wasm)>[
        (
          _assetHref('$_packageAssetKeyPrefix$_workerFileName'),
          _assetHref('$_packageAssetKeyPrefix$_wasmFileName'),
        ),
        (
          _resolveAgainstBase('/$_packageAssetKeyPrefix$_workerFileName'),
          _resolveAgainstBase('/$_packageAssetKeyPrefix$_wasmFileName'),
        ),
      ];

      (String, String)? chosen;
      for (final pair in candidateDirs) {
        if (await _isUsableScriptUrl(pair.$1)) {
          chosen = pair;
          break;
        }
      }

      if (chosen == null) {
        if (_explicitWorkerUrl != null) {
          _resolvedWorkerUrl = _resolveAgainstBase(_explicitWorkerUrl);
          _resolvedWasmUrl = _assetHref('$_packageAssetKeyPrefix$_wasmFileName');
        } else {
          throw const PdfEngineException(
            PdfEngineError.unavailable,
            'Could not locate flutter_pdfview_rust web worker asset '
            '(pdf_worker.js). Ensure flutter_pdfview_rust is listed in '
            'pubspec.yaml and web assets were bundled.',
          );
        }
      } else {
        _resolvedWorkerUrl = _explicitWorkerUrl != null
            ? _resolveAgainstBase(_explicitWorkerUrl)
            : chosen.$1;
        _resolvedWasmUrl = chosen.$2;
      }
    }

    final wasmUrl = overrideWasm != null ? _resolveAgainstBase(overrideWasm) : _resolvedWasmUrl!;
    return (_resolvedWorkerUrl!, wasmUrl);
  }

  String _assetHref(String assetKey) {
    final assetUrl = ui_web.assetManager.getAssetUrl(assetKey);
    return _resolveAgainstBase(assetUrl);
  }

  String _resolveAgainstBase(String url) => resolveAgainstBase(url);

  /// Resolves [url] against [baseUri] (defaulting to `document.baseURI`) so
  /// relative Flutter asset paths honor non-root `<base href>` values.
  @visibleForTesting
  static String resolveAgainstBase(String url, {String? baseUri}) {
    return web.URL(url, baseUri ?? web.document.baseURI).href;
  }

  Future<bool> _isUsableScriptUrl(String url) async {
    try {
      final response = await web.window.fetch(url.toJS).toDart;
      if (!response.ok) {
        return false;
      }
      final contentType = (response.headers.get('content-type') ?? '').toLowerCase();
      // Reject SPA HTML fallbacks that return HTTP 200 with index.html.
      if (contentType.contains('text/html')) {
        return false;
      }
      return true;
    } on Object {
      return false;
    }
  }

  Future<_WorkerReply> _enqueue({
    required int generation,
    required int? docHandle,
    required JSObject Function(int id) buildMessage,
    List<JSAny>? transfer,
    WorkPriority priority = WorkPriority.normal,
  }) {
    final op = _QueuedOp(
      generation: generation,
      docHandle: docHandle,
      buildMessage: buildMessage,
      transfer: transfer,
    );
    return _enqueueOp(op, priority);
  }

  Future<_WorkerReply> _enqueueOp(_QueuedOp op, WorkPriority priority) {
    if (_disposed) {
      op.completer.completeError(
        const PdfEngineException(PdfEngineError.unavailable, 'Engine has been disposed.'),
      );
      return op.completer.future;
    }
    if (op.generation != _generation || _worker == null) {
      op.completer.completeError(
        const PdfEngineException(
          PdfEngineError.internal,
          'Document invalidated by a WebAssembly trap; reopen the document.',
        ),
      );
      return op.completer.future;
    }
    _queue.add(op, priority);
    _pumpQueue();
    return op.completer.future;
  }

  void _pumpQueue() {
    if (_inFlight != null) {
      return;
    }
    final worker = _worker;
    if (worker == null) {
      return;
    }

    while (_queue.isNotEmpty) {
      final next = _queue.removeFirst();
      if (next.cancelled || next.completer.isCompleted) {
        continue;
      }
      if (next.generation != _generation) {
        next.completer.completeError(
          const PdfEngineException(
            PdfEngineError.internal,
            'Document invalidated by a WebAssembly trap; reopen the document.',
          ),
        );
        continue;
      }
      final id = _nextRequestId++;
      next.requestId = id;
      _inFlight = next;
      try {
        final message = next.buildMessage(id);
        if (next.transfer != null && next.transfer!.isNotEmpty) {
          worker.postMessage(message, next.transfer!.toJS);
        } else {
          worker.postMessage(message);
        }
        return;
      } on Object catch (e) {
        _inFlight = null;
        next.completer.completeError(
          PdfEngineException(PdfEngineError.internal, 'Could not reach the PDF worker: $e'),
        );
      }
    }
  }

  void _handleWorkerReply(_WorkerReply reply) {
    final active = _inFlight;
    if (active == null || active.requestId != reply.id) {
      return;
    }
    _inFlight = null;

    if (reply.trapped) {
      final detail = reply.message ?? 'WebAssembly runtime error';
      final exception = PdfEngineException(
        PdfEngineError.internal,
        'WebAssembly engine trapped: $detail',
      );
      if (!active.completer.isCompleted) {
        active.completer.completeError(exception);
      }
      _resetWorker(
        const PdfEngineException(
          PdfEngineError.internal,
          'PDF engine worker restarted after a WebAssembly trap; reopen the document.',
        ),
      );
      return;
    }

    if (!active.completer.isCompleted) {
      if (reply.ok || reply.openBuffer != null) {
        active.completer.complete(reply);
      } else {
        active.completer.completeError(_replyToException(reply));
      }
    }
    _pumpQueue();
  }

  void _handleWorkerTrap(String message) {
    final active = _inFlight;
    _inFlight = null;
    if (active != null && !active.completer.isCompleted) {
      active.completer.completeError(PdfEngineException(PdfEngineError.internal, message));
    }
    _resetWorker(
      const PdfEngineException(
        PdfEngineError.internal,
        'PDF engine worker restarted after a WebAssembly trap; reopen the document.',
      ),
    );
  }

  void _resetWorker(PdfEngineException queuedError) {
    final oldWorker = _worker;
    _worker = null;
    _initFuture = null;
    _generation++;

    final active = _inFlight;
    _inFlight = null;
    if (active != null && !active.completer.isCompleted) {
      active.completer.completeError(queuedError);
    }

    while (_queue.isNotEmpty) {
      final op = _queue.removeFirst();
      if (!op.completer.isCompleted) {
        op.completer.completeError(queuedError);
      }
    }

    oldWorker?.terminate();
  }

  bool _cancelQueuedOp(_QueuedOp op) {
    if (op.cancelled) {
      return true;
    }
    op.cancelled = true;
    // If still in the pending queue (has not started on the worker), drop it
    // immediately so the worker never executes it.
    if (_queue.remove(op)) {
      return true;
    }
    return false;
  }

  void _failQueuedOpsForDocument(int generation, int docHandle) {
    _queue.removeWhere((op) {
      if (op.generation != generation || op.docHandle != docHandle) return false;
      if (!op.completer.isCompleted) {
        op.completer.completeError(
          const PdfEngineException(PdfEngineError.invalidArgument, 'Document is closed.'),
        );
      }
      return true;
    });
  }

  PdfEngineException _replyToException(_WorkerReply reply) {
    if (reply.errorCode == 'unavailable') {
      return PdfEngineException(
        PdfEngineError.unavailable,
        reply.message ?? 'PDF WebAssembly engine is unavailable.',
      );
    }
    final abiError = reply.abiError;
    if (abiError != null) {
      return abiErrorToException(abiError, reply.message);
    }
    return PdfEngineException(
      PdfEngineError.internal,
      reply.message ?? 'Unexpected PDF worker failure.',
    );
  }
}

final class _WebSnapshot implements PdfFileSnapshot {
  _WebSnapshot(this.engine, this.bytes);

  final WebPdfEngine engine;

  /// Null while the worker has them, and for good if it stops before it returns them.
  Uint8List? bytes;
  Future<void> _idle = Future.value();

  @override
  Future<PdfEngineDocument> open({String? password}) {
    // Only one password attempt may own the transferred bytes at a time.
    final result = _idle.then((_) {
      final held = bytes;
      if (held == null) {
        throw const PdfEngineException(
          PdfEngineError.internal,
          'The PDF worker stopped with this document; load it again.',
        );
      }
      return engine._open(held, password, this);
    });
    _idle = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<void> close() async {
    await _idle;
    if (bytes case final held?) releaseBuffer(held);
  }
}

final class _WebPdfDocument implements PdfFontDocument, PdfRenderCache {
  _WebPdfDocument(
    this._engine,
    this._generation,
    this._handle,
    this.pageSizes, {
    required this.missingFonts,
  });

  final WebPdfEngine _engine;
  final int _generation;
  final int _handle;

  @override
  final List<Size> pageSizes;

  @override
  int missingFonts;

  bool _closed = false;
  Future<void>? _closeFuture;

  PdfEngineException? _checkUsable() {
    if (_closed) {
      return const PdfEngineException(PdfEngineError.invalidArgument, 'Document is closed.');
    }
    if (_generation != _engine._generation || _engine._worker == null) {
      return const PdfEngineException(
        PdfEngineError.internal,
        'Document invalidated by a WebAssembly trap; reopen the document.',
      );
    }
    return null;
  }

  @override
  Future<void> addFont(Uint8List font, int scripts) async {
    if (font.isEmpty) throw const PdfEngineException(PdfEngineError.invalid);
    final buffer = Uint8List.fromList(font).buffer.toJS;
    await _engine._enqueue(
      generation: _generation,
      docHandle: null,
      buildMessage: (id) =>
          _WorkerRequest.addFont(id: id, type: 'addFont', data: buffer, fonts: scripts),
      transfer: <JSAny>[buffer],
    );
  }

  @override
  Future<void> trimMemory() async {
    if (_checkUsable() != null) return;
    await _engine._enqueue(
      generation: _generation,
      docHandle: _handle,
      priority: WorkPriority.urgent,
      buildMessage: (id) => _WorkerRequest.trimMemory(id: id, type: 'trimMemory', doc: _handle),
    );
  }

  @override
  Future<void> refreshFonts() async {
    final unusable = _checkUsable();
    if (unusable != null) {
      throw unusable;
    }
    final reply = await _engine._enqueue(
      generation: _generation,
      docHandle: _handle,
      buildMessage: (id) => _WorkerRequest.refreshFonts(id: id, type: 'refreshFonts', doc: _handle),
    );
    missingFonts = reply.missingFonts;
  }

  @override
  PdfRenderTask render(PdfRenderRequest request) {
    final unusable = _checkUsable();
    if (unusable != null) {
      return _FailedRenderTask(unusable);
    }

    final flags = request.dark ? _fpvRenderDark : 0;
    final op = _QueuedOp(
      generation: _generation,
      docHandle: _handle,
      buildMessage: (id) => _WorkerRequest.render(
        id: id,
        type: 'render',
        doc: _handle,
        page: request.pageIndex,
        scale: request.scale,
        x: request.x,
        y: request.y,
        width: request.width,
        height: request.height,
        flags: flags,
        tint: request.tint?.toARGB32(),
      ),
    );
    final replyFuture = _engine._enqueueOp(
      op,
      request.background ? WorkPriority.background : WorkPriority.urgent,
    );
    return _WebPdfRenderTask(_engine, op, replyFuture);
  }

  @override
  Future<PdfTextPage> pageText(int pageIndex) async {
    final unusable = _checkUsable();
    if (unusable != null) {
      throw unusable;
    }
    final reply = await _engine._enqueue(
      generation: _generation,
      docHandle: _handle,
      buildMessage: (id) => _WorkerRequest.pageText(
        id: id,
        type: 'pageText',
        doc: _handle,
        page: pageIndex,
        packed: true,
      ),
    );
    if ((reply.text, reply.edges) case (final String text, final JSArrayBuffer edges)) {
      return PdfTextPage.packed(text: text, edges: edges.toDart.asFloat32List());
    }
    // A worker script that the browser kept from an earlier version sends JSON.
    final json = reply.json;
    if (json == null) {
      throw const PdfEngineException(PdfEngineError.internal, 'Missing page text payload.');
    }
    return decodePageTextJson(json);
  }

  @override
  Future<List<PdfPageLink>> pageLinks(int pageIndex) async {
    final unusable = _checkUsable();
    if (unusable != null) {
      throw unusable;
    }
    final reply = await _engine._enqueue(
      generation: _generation,
      docHandle: _handle,
      buildMessage: (id) =>
          _WorkerRequest.pageQuery(id: id, type: 'pageLinks', doc: _handle, page: pageIndex),
    );
    final json = reply.json;
    if (json == null) {
      throw const PdfEngineException(PdfEngineError.internal, 'Missing page links payload.');
    }
    return decodePageLinksJson(json);
  }

  @override
  Future<List<PdfOutlineEntry>> outline() async {
    final unusable = _checkUsable();
    if (unusable != null) {
      throw unusable;
    }
    final reply = await _engine._enqueue(
      generation: _generation,
      docHandle: _handle,
      buildMessage: (id) =>
          _WorkerRequest.pageQuery(id: id, type: 'outline', doc: _handle, page: 0),
    );
    final json = reply.json;
    if (json == null) {
      throw const PdfEngineException(PdfEngineError.internal, 'Missing outline payload.');
    }
    return decodeOutlineJson(json);
  }

  @override
  Future<void> close() {
    if (_closeFuture != null) {
      return _closeFuture!;
    }
    _closed = true;
    _engine._failQueuedOpsForDocument(_generation, _handle);

    // If the worker already died from a trap, its linear memory is gone so
    // there is nothing left to free.
    if (_generation != _engine._generation || _engine._worker == null) {
      _closeFuture = Future<void>.value();
      return _closeFuture!;
    }

    _closeFuture = _engine
        ._enqueue(
          generation: _generation,
          docHandle: _handle,
          priority: WorkPriority.urgent,
          buildMessage: (id) => _WorkerRequest.close(id: id, type: 'close', doc: _handle),
        )
        .then<void>((_) {})
        .catchError((Object _) {
          // A trap during close still releases the worker; close stays clean.
        });
    return _closeFuture!;
  }
}

final class _WebPdfRenderTask implements PdfUploadTask {
  _WebPdfRenderTask(this._engine, this._op, Future<_WorkerReply> replyFuture) {
    unawaited(
      replyFuture.then(
        (reply) {
          if (_completer.isCompleted) {
            return;
          }
          if (_op.cancelled) {
            if (reply.pixels case final buffer?) releaseBuffer(buffer.toDart.asUint8List());
            _completer.complete(null);
            return;
          }
          final buffer = reply.pixels;
          if (buffer == null) {
            _completer.completeError(
              const PdfEngineException(PdfEngineError.internal, 'Missing pixel buffer.'),
            );
            return;
          }
          _completer.complete(buffer.toDart.asUint8List());
        },
        onError: (Object error, StackTrace stackTrace) {
          if (_completer.isCompleted) {
            return;
          }
          if (_op.cancelled) {
            _completer.complete(null);
            return;
          }
          _completer.completeError(error, stackTrace);
        },
      ),
    );
  }

  final WebPdfEngine _engine;
  final _QueuedOp _op;
  final Completer<Uint8List?> _completer = Completer<Uint8List?>();

  bool? _forUpload;
  Uint8List? _upload;

  @override
  Future<Uint8List?> get pixels {
    if (_forUpload == true) throw StateError('Pixels already taken for upload.');
    _forUpload = false;
    return _completer.future;
  }

  @override
  Future<Uint8List?> takePixels() {
    if (_forUpload != null) throw StateError('Pixels already requested.');
    _forUpload = true;
    return _completer.future.then((pixels) => _upload = pixels);
  }

  @override
  void releasePixels() {
    if (_upload case final pixels?) {
      _upload = null;
      releaseBuffer(pixels);
    }
  }

  @override
  void promote() => _engine._queue.promote(_op);

  @override
  void cancel() {
    if (_completer.isCompleted) {
      return;
    }
    final droppedBeforeStart = _engine._cancelQueuedOp(_op);
    if (droppedBeforeStart) {
      // Complete the internal op completer cleanly so nothing leaks, then
      // resolve pixels to null immediately.
      if (!_op.completer.isCompleted) {
        _completer.complete(null);
      }
    }
  }
}

final class _WorkerScriptBlockedException implements Exception {
  const _WorkerScriptBlockedException(this.message);

  final String message;

  PdfEngineException asEngineException() => PdfEngineException(PdfEngineError.unavailable, message);
}

final class _FailedRenderTask implements PdfRenderTask {
  _FailedRenderTask(PdfEngineException error) : pixels = Future<Uint8List?>.error(error);

  @override
  final Future<Uint8List?> pixels;

  @override
  void promote() {}

  @override
  void cancel() {}
}

final class _QueuedOp {
  _QueuedOp({
    required this.generation,
    required this.docHandle,
    required this.buildMessage,
    this.transfer,
  });

  final int generation;
  final int? docHandle;
  final JSObject Function(int id) buildMessage;
  final List<JSAny>? transfer;
  final Completer<_WorkerReply> completer = Completer<_WorkerReply>();

  int? requestId;
  bool cancelled = false;
}

extension type _WorkerRequest._(JSObject _) implements JSObject {
  external factory _WorkerRequest.init({
    required int id,
    required String type,
    required String wasmUrl,
  });

  external factory _WorkerRequest.open({
    required int id,
    required String type,
    required JSArrayBuffer data,
    required bool returnInput,
    required int fonts,
    String? password,
  });

  external factory _WorkerRequest.addFont({
    required int id,
    required String type,
    required JSArrayBuffer data,
    required int fonts,
  });

  external factory _WorkerRequest.refreshFonts({
    required int id,
    required String type,
    required int doc,
  });

  external factory _WorkerRequest.trimMemory({
    required int id,
    required String type,
    required int doc,
  });

  external factory _WorkerRequest.close({required int id, required String type, required int doc});

  external factory _WorkerRequest.render({
    required int id,
    required String type,
    required int doc,
    required int page,
    required double scale,
    required int x,
    required int y,
    required int width,
    required int height,
    required int flags,
    int? tint,
  });

  external factory _WorkerRequest.pageText({
    required int id,
    required String type,
    required int doc,
    required int page,
    required bool packed,
  });

  external factory _WorkerRequest.pageQuery({
    required int id,
    required String type,
    required int doc,
    required int page,
  });
}

extension type _WorkerReply._(JSObject _) implements JSObject {
  @JS('id')
  external JSNumber? get _id;
  int get id => _id?.toDartInt ?? 0;

  @JS('ok')
  external JSBoolean? get _ok;
  bool get ok => _ok?.toDart ?? false;

  external bool? get returnsInput;
  external JSArrayBuffer? get openBuffer;

  @JS('protocolVersion')
  external JSAny? get _protocolVersion;
  double? get protocolVersion {
    final value = _protocolVersion;
    return value != null && value.isA<JSNumber>() ? (value as JSNumber).toDartDouble : null;
  }

  @JS('trapped')
  external JSBoolean? get _trapped;
  bool get trapped => _trapped?.toDart ?? false;

  @JS('errorCode')
  external JSString? get _errorCode;
  String? get errorCode => _errorCode?.toDart;

  @JS('abiError')
  external JSNumber? get _abiError;
  int? get abiError => _abiError?.toDartInt;

  @JS('message')
  external JSString? get _message;
  String? get message => _message?.toDart;

  @JS('doc')
  external JSNumber? get _doc;
  int? get doc => _doc?.toDartInt;

  @JS('pageSizes')
  external JSArrayBuffer? get pageSizes;

  @JS('missingFonts')
  external JSNumber? get _missingFonts;
  int get missingFonts => _missingFonts?.toDartInt ?? 0;

  @JS('pixels')
  external JSArrayBuffer? get pixels;

  @JS('text')
  external JSString? get _text;
  String? get text => _text?.toDart;

  @JS('edges')
  external JSArrayBuffer? get edges;

  @JS('json')
  external JSString? get _json;
  String? get json => _json?.toDart;
}
