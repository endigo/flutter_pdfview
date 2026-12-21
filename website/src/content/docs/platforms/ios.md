---
title: iOS
description: PDFKit on iOS, its zoom scale, render quality and Flutter platform-view limits.
---

On iOS, `PDFView` shows Apple's [PDFKit](https://developer.apple.com/documentation/pdfkit)
viewer, written in Swift, as a platform view. It needs iOS 13 or later and works with CocoaPods
and Swift Package Manager.

## Zoom scale

`getScale` and `setScale` use PDFKit's own scale, where `1.0` is one logical pixel per PDF
point, so a fitted page has another value, and it changes when the view rotates or resizes.
Multiply by `getFitScale()` to go to a fixed zoom. See
[Navigating and zooming](/guides/navigation/#zoom-scale).

## Render quality

PDFKit draws PDF content as vectors at the screen scale, so text and line art stay sharp when
zooming. The plugin sets the view's content scale to the display's, so the Flutter embedding
never leaves the layer at 1x ([#158](https://github.com/endigo/flutter_pdfview/issues/158)).

## Flutter effects over the viewer

On phones, `PDFView` is a platform view. Flutter composites native views outside its own layer
tree, so some widgets that sample or recolor the scene **do not apply to the PDF pixels**,
especially on iOS. On the web and desktop the viewer is an ordinary widget, and none of this
applies.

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
