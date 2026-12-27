import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:ffi' as ffi show Size;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:ffi/ffi.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfDocumentError, PdfDocumentException, PdfOutlineEntry;

import '../engine.dart';
import '../outline_codec.dart';
import 'library.dart';
import 'tint.dart';
import 'worker_pool.dart';

/// A document as opened by the engine.
typedef OpenedDocument = ({int handle, List<Size> pageSizes, int missingFonts});

/// Maximum input size of this native build, in MiB.
final int maxDocumentMiB = sizeOf<IntPtr>() == 4 ? 512 : 1024;

/// Rejected before allocating a copy of the input.
PdfEngineException get documentTooLarge =>
    PdfEngineException(PdfEngineError.invalidArgument, 'PDF exceeds $maxDocumentMiB MiB.');

PdfEngineException _failure(int code) => switch (code) {
  -1 => const PdfEngineException(PdfEngineError.invalid),
  -2 => const PdfEngineException(PdfEngineError.passwordMissing),
  -3 => const PdfEngineException(PdfEngineError.passwordIncorrect),
  -4 => const PdfEngineException(PdfEngineError.unsupportedEncryption),
  -5 => const PdfEngineException(PdfEngineError.invalidArgument),
  -6 => documentTooLarge,
  -7 => const PdfEngineException(PdfEngineError.unreadable),
  _ => PdfEngineException(PdfEngineError.internal, 'engine error $code'),
};

int _check(int result) => result < 0 ? throw _failure(result) : result;

/// Check before allocating a shared buffer or opening a path.
void checkLibrary() {
  final int version;
  try {
    version = fpvAbiVersion();
  } on ArgumentError catch (error) {
    throw PdfEngineException(
      PdfEngineError.unavailable,
      'The PDF engine library is not bundled with this app: ${error.message}',
    );
  }
  if (version != kEngineAbiVersion) {
    throw PdfEngineException(
      PdfEngineError.unavailable,
      'The PDF engine has ABI version $version, but $kEngineAbiVersion is needed. '
      'Run "flutter clean" and build again.',
    );
  }
}

/// Reads a file into a private native snapshot.
final class SnapshotJob extends WorkerJob<({int handle, int bytes})> {
  /// Reads a snapshot from [path].
  const SnapshotJob(this.path, {required this.temporary});

  /// Only the private Android content URI copy can be unlinked.
  final bool temporary;

  /// Local path.
  final String path;

  @override
  ({int handle, int bytes}) run() {
    checkLibrary();
    // A temporary source can be unlinked as soon as the engine maps it.
    final int bytes = FileStat.statSync(path).size;
    return using((Arena arena) {
      final Uint8List name = utf8.encode(path);
      final Pointer<Uint8> data = arena<Uint8>(name.length)
        ..asTypedList(name.length).setAll(0, name);
      final Uint8List? cache = Platform.isAndroid ? utf8.encode(Directory.systemTemp.path) : null;
      final Pointer<Uint8> directory = cache == null
          ? nullptr
          : (arena<Uint8>(cache.length)..asTypedList(cache.length).setAll(0, cache));
      final int result = fpvSnapshotPath(
        data,
        name.length,
        directory,
        cache?.length ?? 0,
        temporary ? kTemporary : 0,
      );
      if (result == -7) {
        throw PdfDocumentException(
          PdfDocumentError.notFound,
          'cannot create document: File is not readable at $path.',
        );
      }
      return (handle: _check(result), bytes: bytes);
    });
  }
}

/// Opens a snapshot or shared engine buffer on a worker.
final class OpenJob extends WorkerJob<OpenedDocument> {
  /// The caller holds the buffer until the job completes.
  const OpenJob.buffer(this.address, this.length, this.password, this.fonts) : snapshot = null;

  /// Tries a password against a private copy.
  const OpenJob.snapshot(this.snapshot, this.password, this.fonts) : address = 0, length = 0;

  /// Native snapshot handle, if any.
  final int? snapshot;

  /// Address of the shared buffer.
  final int address;

  /// Size of the shared buffer.
  final int length;

  /// The password to try, if any.
  final String? password;

  /// The scripts that the app has fonts for, as in [PdfFontDocument].
  final int fonts;

  @override
  OpenedDocument run() {
    checkLibrary();
    fpvOfferFonts(fonts);
    return using((Arena arena) {
      Pointer<Uint8> secret = nullptr;
      int secretLength = 0;
      if (password case final String password) {
        final Uint8List bytes = utf8.encode(password);
        secretLength = bytes.length;
        // Not null even when empty: null means no password was given.
        secret = arena<Uint8>(secretLength + 1)..asTypedList(secretLength + 1).setAll(0, bytes);
      }
      final int handle = _check(
        snapshot == null
            ? fpvOpenBuffer(Pointer<Uint8>.fromAddress(address), length, secret, secretLength)
            : fpvOpenSnapshot(snapshot!, secret, secretLength),
      );
      try {
        final int count = _check(fpvPageCount(handle));
        final Pointer<Float> sizes = arena<Float>(count * 2 + 1);
        _check(fpvPageSizes(handle, sizes, count * 2));
        return (
          handle: handle,
          pageSizes: <Size>[for (int i = 0; i < count; i++) Size(sizes[i * 2], sizes[i * 2 + 1])],
          missingFonts: _check(fpvMissingFonts(handle)),
        );
      } catch (_) {
        fpvClose(handle);
        rethrow;
      }
    });
  }
}

/// Makes a font in a shared engine buffer available, as in [PdfFontDocument].
final class AddFontJob extends WorkerJob<void> {
  /// The caller holds the buffer until the job completes.
  const AddFontJob(this.address, this.length, this.fonts);

  /// Address of the shared buffer.
  final int address;

  /// Size of the shared buffer.
  final int length;

  /// The scripts to use it for.
  final int fonts;

  @override
  void run() => _check(fpvAddFont(Pointer<Uint8>.fromAddress(address), length, fonts));
}

/// Makes a document use the fonts added since, and returns those still missing.
final class RefreshFontsJob extends WorkerJob<int> {
  /// Refreshes [handle].
  const RefreshFontsJob(this.handle);

  /// The document.
  final int handle;

  @override
  int run() => _check(fpvRefreshFonts(handle));
}

/// Releases cached render data on a background isolate.
final class TrimMemoryJob extends WorkerJob<void> {
  /// Schedules a trim after any draws already in progress on [handle].
  const TrimMemoryJob(this.handle);

  /// The document.
  final int handle;

  @override
  void run() {
    try {
      fpvTrimMemory(handle);
    } on ArgumentError {
      // ABI 5 builds predating cache trimming have no such symbol.
    }
  }
}

/// Closes a document.
final class CloseJob extends WorkerJob<void> {
  /// Closes [handle].
  const CloseJob(this.handle);

  /// The document.
  final int handle;

  @override
  void run() => fpvClose(handle);
}

/// Draws a region and returns the address of its pixels, which the receiver
/// frees with [malloc]. Sending an address avoids copying the pixels.
final class RenderJob extends WorkerJob<int> {
  /// Draws [request] from the document [handle].
  const RenderJob(this.handle, this.request, this.order);

  /// The document.
  final int handle;

  /// What to draw.
  final PdfRenderRequest request;

  /// Counts the requests of the document. Two jobs can start in either order,
  /// and the engine keeps the decoded scan of the latest request.
  final int order;

  @override
  int run() {
    final int length = request.width * request.height * 4;
    if (request.width <= 0 || request.height <= 0) {
      throw const PdfEngineException(PdfEngineError.invalidArgument);
    }
    final Pointer<Uint8> pixels = malloc<Uint8>(length);
    try {
      _check(
        fpvRender(
          handle,
          request.pageIndex,
          request.scale,
          request.x,
          request.y,
          request.width,
          request.height,
          request.dark ? kRenderDark : 0,
          order,
          pixels,
          length,
        ),
      );
      if (request.tint case final Color tint) tintPixels(pixels.asTypedList(length), tint);
    } catch (_) {
      malloc.free(pixels);
      rethrow;
    }
    return pixels.address;
  }
}

Object? _json(int Function(Pointer<Pointer<Uint8>> out, Pointer<ffi.Size> length) call) =>
    jsonDecode(_jsonSource(call));

String _jsonSource(int Function(Pointer<Pointer<Uint8>> out, Pointer<ffi.Size> length) call) {
  return using((Arena arena) {
    final Pointer<Pointer<Uint8>> out = arena<Pointer<Uint8>>();
    final Pointer<ffi.Size> length = arena<ffi.Size>();
    _check(call(out, length));
    try {
      return utf8.decode(out.value.asTypedList(length.value));
    } finally {
      fpvFree(out.value, length.value);
    }
  });
}

Rect _rect(List<Object?> values) => Rect.fromLTRB(
  (values[0]! as num).toDouble(),
  (values[1]! as num).toDouble(),
  (values[2]! as num).toDouble(),
  (values[3]! as num).toDouble(),
);

/// Reads a page's text.
final class TextJob extends WorkerJob<PdfTextPage> {
  /// Reads page [page] of the document [handle].
  const TextJob(this.handle, this.page);

  /// The document.
  final int handle;

  /// Zero-based page index.
  final int page;

  @override
  PdfTextPage run() {
    final Map<String, Object?> json =
        _json((Pointer<Pointer<Uint8>> out, Pointer<ffi.Size> length) {
              return fpvPageText(handle, page, out, length);
            })!
            as Map<String, Object?>;
    final String text = json['text']! as String;
    final List<Object?> edges = json['boxes']! as List<Object?>;
    if (edges.length != text.length * 4) {
      throw const PdfEngineException(PdfEngineError.internal, 'text and boxes differ in length');
    }
    return PdfTextPage.packed(
      text: text,
      edges: Float32List.fromList(<double>[
        for (final Object? edge in edges) (edge! as num).toDouble(),
      ]),
    );
  }
}

/// Reads a page's links.
final class LinksJob extends WorkerJob<List<PdfPageLink>> {
  /// Reads page [page] of the document [handle].
  const LinksJob(this.handle, this.page);

  /// The document.
  final int handle;

  /// Zero-based page index.
  final int page;

  @override
  List<PdfPageLink> run() {
    final List<Object?> json =
        _json((Pointer<Pointer<Uint8>> out, Pointer<ffi.Size> length) {
              return fpvPageLinks(handle, page, out, length);
            })!
            as List<Object?>;
    return <PdfPageLink>[
      for (final Object? entry in json)
        if (entry case final Map<String, Object?> link)
          PdfPageLink(
            rect: _rect(link['rect']! as List<Object?>),
            uri: link['uri'] as String?,
            pageIndex: (link['page'] as num?)?.toInt(),
            target: switch (link['target']) {
              [final num x, final num y] => Offset(x.toDouble(), y.toDouble()),
              _ => null,
            },
          ),
    ];
  }
}

/// Reads the outline of a document.
final class OutlineJob extends WorkerJob<List<PdfOutlineEntry>> {
  /// Reads the outline of the document [handle].
  const OutlineJob(this.handle);

  /// The document.
  final int handle;

  @override
  List<PdfOutlineEntry> run() => decodeOutlineJson(
    _jsonSource((Pointer<Pointer<Uint8>> out, Pointer<ffi.Size> length) {
      return fpvOutline(handle, out, length);
    }),
  );
}
