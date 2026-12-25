---
title: How it is built
description: The packages behind flutter_pdfview, and how to add a platform implementation.
---

flutter_pdfview is a [federated plugin](https://docs.flutter.dev/packages-and-plugins/developing-packages#federated-plugins).
The app-facing package talks to every platform through one interface, so a platform can be added
or replaced without changing your code.

| Package | What it is |
| --- | --- |
| [`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview) | The app-facing package: `PDFView`, `PDFViewController`, the reader building blocks, and the iOS and default Android viewers. |
| [`flutter_pdfview_platform_interface`](https://pub.dev/packages/flutter_pdfview_platform_interface) | The interface every implementation extends, the shared value types, and the method-channel implementation used on iOS and Android. |
| [`flutter_pdfview_rust`](https://pub.dev/packages/flutter_pdfview_rust) | The web, macOS, Windows and Linux implementation: the hayro renderer in Rust, with a viewer in Dart. |
| [`flutter_pdfview_android_rust`](https://pub.dev/packages/flutter_pdfview_android_rust) | Opt-in: that engine and viewer on Android. |
| [`flutter_pdfview_ios_rust`](https://pub.dev/packages/flutter_pdfview_ios_rust) | Opt-in: that engine and viewer on iOS. |
| [`flutter_pdfview_android_pdfium`](https://pub.dev/packages/flutter_pdfview_android_pdfium) | Deprecated: the 1.x PDFium engine on Android. |

## Renderers

- **iOS (13.0+):** [PDFKit](https://developer.apple.com/documentation/pdfkit), in Swift.
- **Android (9.0+):** Jetpack [`androidx.pdf`](https://developer.android.com/jetpack/androidx/releases/pdf)
  (`pdf-viewer`, `pdf-document-service`) on Android's own PDF renderer, in Kotlin.
- **Android (5.0+), deprecated:** [AndroidPdfViewer](https://github.com/barteksc/AndroidPdfViewer) and
  PDFium, in `flutter_pdfview_android_pdfium`.
- **Web, macOS, Windows, Linux, and phones with `flutter_pdfview_android_rust` or
  `flutter_pdfview_ios_rust`:**
  [hayro](https://github.com/LaurenzV/hayro), in Rust, as a native library or WebAssembly, drawn by
  a viewer written in Dart.

## Implementing a platform

Depend on `flutter_pdfview_platform_interface` and **extend** `FlutterPdfViewPlatform`; do not
implement it. New members are added with a default implementation, which only works for
subclasses:

```dart
class FlutterPdfViewMyPlatform extends FlutterPdfViewPlatform {
  static void registerWith(Registrar registrar) {
    FlutterPdfViewPlatform.instance = FlutterPdfViewMyPlatform();
  }

  @override
  Widget buildView({...}) => ...;
}
```

| Type | Purpose |
| --- | --- |
| `FlutterPdfViewPlatform` | What an implementation extends; `buildView` returns the widget hosting the viewer. |
| `PdfViewPlatformController` | Drives one view: paging, zoom, scrolling, screenshots, unlocking and text search. |
| `PdfOutlinePlatformController`, `PdfSelectionPlatformController`, `PdfLayoutPlatformController`, `PdfZoomPlatformController`, `PdfCoordinatesPlatformController` | Optional: a controller implements them as well when it can read outlines, report selection areas, report layout features, tell its fit scale or convert places. A controller without one counts as unsupported. |
| `PdfViewCreationParams`, `PdfViewSettings` | The document source and settings, and the changes pushed on rebuild. |
| `PdfViewCallbacks` | The viewer events an implementation reports back. |

`PdfColorMode.system` is resolved to `light` or `dark` before it reaches an implementation.

### Text layer contract

1. With no text layer, `isTextLayerSupported()` returns `false`.
2. Query methods (`searchText`, match navigation, `getSelectedText`) **throw**
   `UnsupportedError`. A Dart platform controller throws it itself, since `PDFViewController`
   passes errors through unchanged. A native view behind `MethodChannelFlutterPdfView` replies
   with `PlatformException(code: kPdfTextLayerUnsupportedCode)`, which the method-channel
   controller turns into `UnsupportedError`. Never return an empty list: that means
   "searched, found nothing".
3. `clearSearch` and `clearSelection` may do nothing when unsupported.
4. When supported, an empty `searchText` result always means "no matches".

### Versioning

A new method with a default implementation, or a new optional parameter, is not breaking.
Removing or renaming anything, or adding a required parameter, needs a major version. New
controller operations go into an optional interface of their own, which the app-facing package
tests for with `is`.
