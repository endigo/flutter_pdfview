## 1.2.2

- **Deprecated**: use [`flutter_pdfview_android_rust`](https://pub.dev/packages/flutter_pdfview_android_rust)
  instead. This package keeps working with `flutter_pdfview` 2.x, but gets no new features. Apps for
  Android 5 and 6 can stay on it. The README says how to move
- No code changes

## 1.2.1

- Add an example with horizontal paging and a password, and a link to the
  [documentation](https://endigo.github.io/flutter_pdfview/platforms/android/)
- No code changes

## 1.2.0

For `flutter_pdfview` 2.3.0.

- Draw the app's highlights and markers (`annotations`)
- The platform view is now a container with the PDF view in it

## 1.1.0

For `flutter_pdfview` 2.2.0.

- Add sepia pages, `onPageTap`, `enableDoubleTap`, `animatePageChanges` and `getOutline`
- `setScale` keeps the middle of the view where it is. It used to end on another page
- `pageMode` and `rtl` have no effect: AndroidPdfViewer shows one page at a time, from left
  to right. The log says so once

## 1.0.0

Stable 1.0.0 release of the opt-in PDFium Android engine for `flutter_pdfview ^2.0.0`.

- Copy `PdfSource.asset` on a worker thread to a per-view temporary file and remove it on `dispose()`. Report missing assets and other I/O failures separately
- Cancel only the plugin's own size-settle callback on `dispose()` so pending `PixelCopy` screenshot callbacks are not dropped
- Sync runtime `updateSettings` updates (`enableSwipe`, `pageFling`, `pageSnap`, `minZoom`, `maxZoom`) cleanly, ignore unknown future setting keys, and remove dead `nightMode` / `libc++_shared.so` / `enableJetifier` configuration
- Guard `setPosition` on unloaded views, accept any `Number` in `setPosition`/`setScale`, and fix `uri.path` nullability

## 1.0.0-beta.2

- Fix consumer ProGuard/R8 rules for release builds: keep `com.shockwave.**` members called from JNI (`PdfPasswordException`, `Size`) and `PDFView`'s `currentXOffset`/`currentYOffset` fields accessed reflectively for `PageAlignment.top`.

## 1.0.0-beta.1

- Initial release: the AndroidPdfViewer / PDFium engine that `flutter_pdfview`
  1.x bundled, split out as an opt-in Android implementation for apps that need
  horizontal paging (`swipeHorizontal`, `pageFling`, `pageSnap`) or Android
  5.0–8.1. Behaviour is unchanged from `flutter_pdfview` 2.0.0-beta.1's Android
  engine.
- Opens `PdfSource.asset` documents straight from the APK (`assetPath`), and
  reports a missing asset through `onError`.
