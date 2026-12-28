/// The C ABI of the engine, resolved from the code asset that
/// `hook/build.dart` bundles. See `rust/include/flutter_pdfview_engine.h`.
@DefaultAsset('package:flutter_pdfview_rust/src/engine/ffi/bindings.dart')
library;

// The C header documents these functions.
// ignore_for_file: public_member_api_docs

import 'dart:ffi';

/// The ABI version these bindings are written for.
const int kEngineAbiVersion = 5;
const int kTemporary = 1;

/// Render flag: invert luminance, keep hue.
const int kRenderDark = 1;

@Native<Uint32 Function()>(symbol: 'fpv_abi_version', isLeaf: true)
external int fpvAbiVersion();

@Native<Void Function(Pointer<Uint8>, Size)>(symbol: 'fpv_free')
external void fpvFree(Pointer<Uint8> ptr, int len);

@Native<Pointer<Uint8> Function(Size)>(symbol: 'fpv_alloc')
external Pointer<Uint8> fpvAlloc(int len);

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size)>(symbol: 'fpv_open_buffer')
external int fpvOpenBuffer(Pointer<Uint8> data, int len, Pointer<Uint8> password, int passwordLen);

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint32)>(
  symbol: 'fpv_open_path',
)
external int fpvOpenPath(
  Pointer<Uint8> path,
  int len,
  Pointer<Uint8> password,
  int passwordLen,
  Pointer<Uint8> cache,
  int cacheLen,
  int flags,
);

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint32)>(
  symbol: 'fpv_snapshot_path',
)
external int fpvSnapshotPath(
  Pointer<Uint8> path,
  int len,
  Pointer<Uint8> cache,
  int cacheLen,
  int flags,
);

@Native<Int32 Function(Int32, Pointer<Uint8>, Size)>(symbol: 'fpv_open_snapshot')
external int fpvOpenSnapshot(int snapshot, Pointer<Uint8> password, int passwordLen);

@Native<Void Function(Uint32)>(symbol: 'fpv_offer_fonts')
external void fpvOfferFonts(int scripts);

@Native<Int32 Function(Pointer<Uint8>, Size, Uint32)>(symbol: 'fpv_add_font')
external int fpvAddFont(Pointer<Uint8> data, int len, int scripts);

@Native<Int32 Function(Int32)>(symbol: 'fpv_missing_fonts')
external int fpvMissingFonts(int doc);

@Native<Int32 Function(Int32)>(symbol: 'fpv_trim_memory')
external int fpvTrimMemory(int doc);

@Native<Int32 Function(Int32)>(symbol: 'fpv_refresh_fonts')
external int fpvRefreshFonts(int doc);

@Native<Void Function(Int32)>(symbol: 'fpv_close')
external void fpvClose(int doc);

@Native<Int32 Function(Int32)>(symbol: 'fpv_page_count')
external int fpvPageCount(int doc);

@Native<Int32 Function(Int32, Pointer<Float>, Size)>(symbol: 'fpv_page_sizes')
external int fpvPageSizes(int doc, Pointer<Float> out, int capacity);

@Native<
  Int32 Function(
    Int32,
    Int32,
    Float,
    Int32,
    Int32,
    Int32,
    Int32,
    Uint32,
    Uint32,
    Pointer<Uint8>,
    Size,
  )
>(symbol: 'fpv_render')
external int fpvRender(
  int doc,
  int page,
  double scale,
  int x,
  int y,
  int width,
  int height,
  int flags,
  int order,
  Pointer<Uint8> out,
  int outLen,
);

@Native<Int32 Function(Int32, Int32, Pointer<Pointer<Uint8>>, Pointer<Size>)>(
  symbol: 'fpv_page_text',
)
external int fpvPageText(int doc, int page, Pointer<Pointer<Uint8>> out, Pointer<Size> outLen);

@Native<Int32 Function(Int32, Int32, Pointer<Pointer<Uint8>>, Pointer<Size>)>(
  symbol: 'fpv_page_links',
)
external int fpvPageLinks(int doc, int page, Pointer<Pointer<Uint8>> out, Pointer<Size> outLen);

@Native<Int32 Function(Int32, Pointer<Pointer<Uint8>>, Pointer<Size>)>(symbol: 'fpv_outline')
external int fpvOutline(int doc, Pointer<Pointer<Uint8>> out, Pointer<Size> outLen);
