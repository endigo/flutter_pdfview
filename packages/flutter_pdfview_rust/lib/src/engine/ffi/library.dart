import 'dart:ffi';
import 'dart:io';

import 'bindings.dart' as native;

export 'bindings.dart' show kEngineAbiVersion, kRenderDark, kTemporary;

/// The engine on phones, where `flutter_pdfview_android_rust` or
/// `flutter_pdfview_ios_rust` bundles it.
///
/// A package can only bundle libraries under its own name, so the `@Native`
/// bindings of this package do not find that one.
final DynamicLibrary? _phone = Platform.isAndroid
    ? DynamicLibrary.open('libflutter_pdfview_engine.so')
    : Platform.isIOS
    ? DynamicLibrary.open('flutter_pdfview_engine.framework/flutter_pdfview_engine')
    : null;

typedef _PageJsonNative = Int32 Function(Int32, Int32, Pointer<Pointer<Uint8>>, Pointer<Size>);
typedef _PageJson = int Function(int, int, Pointer<Pointer<Uint8>>, Pointer<Size>);

/// `fpv_abi_version`. Like the rest, throws an [ArgumentError] when the app has
/// no engine.
final int Function() fpvAbiVersion =
    _phone?.lookupFunction<Uint32 Function(), int Function()>('fpv_abi_version', isLeaf: true) ??
    native.fpvAbiVersion;

/// `fpv_free`.
final void Function(Pointer<Uint8>, int) fpvFree =
    _phone?.lookupFunction<Void Function(Pointer<Uint8>, Size), void Function(Pointer<Uint8>, int)>(
      'fpv_free',
    ) ??
    native.fpvFree;

/// `fpv_alloc`.
final Pointer<Uint8> Function(int) fpvAlloc =
    _phone?.lookupFunction<Pointer<Uint8> Function(Size), Pointer<Uint8> Function(int)>(
      'fpv_alloc',
    ) ??
    native.fpvAlloc;

/// `fpv_open_buffer`.
final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int) fpvOpenBuffer =
    _phone?.lookupFunction<
      Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size),
      int Function(Pointer<Uint8>, int, Pointer<Uint8>, int)
    >('fpv_open_buffer') ??
    native.fpvOpenBuffer;

/// `fpv_open_path`.
final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint8>, int, int) fpvOpenPath =
    _phone?.lookupFunction<
      Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint32),
      int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint8>, int, int)
    >('fpv_open_path') ??
    native.fpvOpenPath;

/// `fpv_snapshot_path`.
final int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, int) fpvSnapshotPath =
    _phone?.lookupFunction<
      Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Uint32),
      int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, int)
    >('fpv_snapshot_path') ??
    native.fpvSnapshotPath;

/// `fpv_open_snapshot`.
final int Function(int, Pointer<Uint8>, int) fpvOpenSnapshot =
    _phone?.lookupFunction<
      Int32 Function(Int32, Pointer<Uint8>, Size),
      int Function(int, Pointer<Uint8>, int)
    >('fpv_open_snapshot') ??
    native.fpvOpenSnapshot;

/// `fpv_offer_fonts`.
final void Function(int) fpvOfferFonts =
    _phone?.lookupFunction<Void Function(Uint32), void Function(int)>('fpv_offer_fonts') ??
    native.fpvOfferFonts;

/// `fpv_add_font`.
final int Function(Pointer<Uint8>, int, int) fpvAddFont =
    _phone?.lookupFunction<
      Int32 Function(Pointer<Uint8>, Size, Uint32),
      int Function(Pointer<Uint8>, int, int)
    >('fpv_add_font') ??
    native.fpvAddFont;

/// `fpv_missing_fonts`.
final int Function(int) fpvMissingFonts =
    _phone?.lookupFunction<Int32 Function(Int32), int Function(int)>('fpv_missing_fonts') ??
    native.fpvMissingFonts;

/// `fpv_trim_memory`, optional on older ABI 5 builds.
final int Function(int) fpvTrimMemory =
    _phone?.lookupFunction<Int32 Function(Int32), int Function(int)>('fpv_trim_memory') ??
    native.fpvTrimMemory;

/// `fpv_refresh_fonts`.
final int Function(int) fpvRefreshFonts =
    _phone?.lookupFunction<Int32 Function(Int32), int Function(int)>('fpv_refresh_fonts') ??
    native.fpvRefreshFonts;

/// `fpv_close`.
final void Function(int) fpvClose =
    _phone?.lookupFunction<Void Function(Int32), void Function(int)>('fpv_close') ??
    native.fpvClose;

/// `fpv_page_count`.
final int Function(int) fpvPageCount =
    _phone?.lookupFunction<Int32 Function(Int32), int Function(int)>('fpv_page_count') ??
    native.fpvPageCount;

/// `fpv_page_sizes`.
final int Function(int, Pointer<Float>, int) fpvPageSizes =
    _phone?.lookupFunction<
      Int32 Function(Int32, Pointer<Float>, Size),
      int Function(int, Pointer<Float>, int)
    >('fpv_page_sizes') ??
    native.fpvPageSizes;

/// `fpv_render`.
final int Function(int, int, double, int, int, int, int, int, int, Pointer<Uint8>, int) fpvRender =
    _phone?.lookupFunction<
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
      ),
      int Function(int, int, double, int, int, int, int, int, int, Pointer<Uint8>, int)
    >('fpv_render') ??
    native.fpvRender;

/// `fpv_page_text`.
final int Function(int, int, Pointer<Pointer<Uint8>>, Pointer<Size>) fpvPageText =
    _phone?.lookupFunction<_PageJsonNative, _PageJson>('fpv_page_text') ?? native.fpvPageText;

/// `fpv_page_links`.
final int Function(int, int, Pointer<Pointer<Uint8>>, Pointer<Size>) fpvPageLinks =
    _phone?.lookupFunction<_PageJsonNative, _PageJson>('fpv_page_links') ?? native.fpvPageLinks;

/// `fpv_outline`.
final int Function(int, Pointer<Pointer<Uint8>>, Pointer<Size>) fpvOutline =
    _phone?.lookupFunction<
      Int32 Function(Int32, Pointer<Pointer<Uint8>>, Pointer<Size>),
      int Function(int, Pointer<Pointer<Uint8>>, Pointer<Size>)
    >('fpv_outline') ??
    native.fpvOutline;
