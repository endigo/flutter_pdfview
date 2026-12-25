---
title: iOS
description: PDFKit and the opt-in Rust engine on iOS, zoom scale, render quality and Flutter platform-view limits.
---

On iOS, `PDFView` shows Apple's [PDFKit](https://developer.apple.com/documentation/pdfkit)
viewer, written in Swift, as a platform view. It needs iOS 13 or later and works with CocoaPods
and Swift Package Manager.

## The Rust engine

An app can use the engine and viewer of the [web and desktop](/platforms/web-desktop/) on iOS
instead. Add its package next to `flutter_pdfview`:

```yaml title="pubspec.yaml"
dependencies:
  flutter_pdfview: ^2.7.0
  flutter_pdfview_ios_rust: ^0.1.0
```

Nothing else changes in your code, unless it relies on PDFKit's [zoom scale](#zoom-scale). You do not
need Rust: the first build downloads the engine and checks its SHA-256 sum.

| | Default (PDFKit) | `flutter_pdfview_ios_rust` |
|---|---|---|
| Minimum iOS | 13 | 13 |
| Drawn as | Platform view | Flutter widget, so `ColorFiltered`, `ShaderMask` and `Opacity` apply to the pages |
| [Widgets on pages](/guides/page-widgets/) | ❌ | ✅ |
| `getScale` and `setScale` | `1.0` is one logical pixel per PDF point | `1.0` is the fitted page, as on every other platform |
| `setPage(withAnimation:)` | Ignored | ✅ |
| Right-to-left pairs of pages with different sizes | Drawn in the wrong places in some modes | ✅ |
| Form fields without an appearance | Usually drawn | Drawn, except signatures |
| Chinese text whose font is not in the PDF | ✅ | Some characters are missing |

App Store Connect may ask why the engine reads details of files. See the
[package's limitations](https://pub.dev/packages/flutter_pdfview_ios_rust#limitations).

### Speed and memory

Lower is better, and the better of each row is bold:

| | Default (PDFKit) | `flutter_pdfview_ios_rust` |
|---|---|---|
| Open a 36-page guide | 354 ms | **75 ms** |
| Open 1000 pages of text | 395 ms | **75 ms** |
| Open a scan (300 dpi) | 395 ms | **107 ms** |
| Open detailed vector drawings | 611 ms | **158 ms** |
| Jump to a page, 1000 pages of text | **50 ms** | 65 ms |
| Jump to a page, scan | 160 ms | **100 ms** |
| Jump to a page, detailed vector drawings | 365 ms | **133 ms** |
| Zoom in, 1000 pages of text | **49 ms** | 66 ms |
| Zoom in, scan | 148 ms | **103 ms** |
| Zoom in, detailed vector drawings | **100 ms** | 112 ms |
| Memory, 1000 pages of text | 230 MB | **165 MB** |
| Memory, scan | 258 MB | **197 MB** |
| Added to the app | **Nothing** | 6 MB, 3 MB compressed |

Measured in release mode on one phone, an iPhone 15 Pro with a beta of iOS 27.4, just before 2.7.0:
the median of three rounds, from the request until the page stops changing on screen. The times come
from recorded frames, so differences of less than about 17 ms mean little. Memory is that of the whole
app.

The rest of this page is about PDFKit.

## Zoom scale

With PDFKit, `getScale` and `setScale` use PDFKit's own scale, where `1.0` is one logical pixel per PDF
point, so a fitted page has another value, and it changes when the view rotates or resizes.
Multiply by `getFitScale()` to go to a fixed zoom. See
[Navigating and zooming](/guides/navigation/#zoom-scale).

## Render quality

PDFKit draws PDF content as vectors at the screen scale, so text and line art stay sharp when
zooming. The plugin sets the view's content scale to the display's, so the Flutter embedding
never leaves the layer at 1x ([#158](https://github.com/endigo/flutter_pdfview/issues/158)).

## Flutter effects over the viewer

With the default engines on phones, `PDFView` is a platform view. Flutter composites native views outside its own layer
tree, so some widgets that sample or recolor the scene **do not apply to the PDF pixels**,
especially on iOS. On the web and desktop, and with the [Rust engine](#the-rust-engine), the viewer
is an ordinary widget, and none of this applies.

| Widget | Over an iOS platform view |
|:-------|:------|
| `ColorFiltered`, `ShaderMask` | ❌ Not supported |
| `BackdropFilter` | ⚠️ Partly, needs a recent Flutter |

This is a Flutter limit, documented under
[iOS platform view composition limitations](https://docs.flutter.dev/platform-integration/ios/platform-views#composition-limitations).
Wrapping `PDFView` in `ColorFiltered` paints a tint *under* the native view and leaves the
pages unchanged ([#213](https://github.com/endigo/flutter_pdfview/issues/213)). Instead:

1. **Dark pages:** use [`colorMode: PdfColorMode.dark`](/guides/appearance/#color-mode), or
   `system` to follow the app's theme.
2. **Blur under a sheet:** place the `BackdropFilter` so it samples Flutter-drawn content, use a
   semi-transparent scrim, or blur a screenshot of the page.
3. **A one-off filtered preview:** take a screenshot and filter the image:

```dart
// A full path: a bare file name fails. getTemporaryDirectory is from path_provider.
final Directory dir = await getTemporaryDirectory();
final String path = await controller.getScreenshot('${dir.path}/preview.png');
ColorFiltered(
  colorFilter: const ColorFilter.mode(Colors.grey, BlendMode.saturation),
  child: Image.file(File(path)),
);
```

## Known issues

- Right-to-left pairs of pages with different sizes are drawn in the wrong places when they
  scroll vertically, or with `animatePageChanges: false`. Pages of the same size are right, and
  so is normal horizontal paging.
- `pageSnap` is not supported; `pageFling` turns one page at a time.
