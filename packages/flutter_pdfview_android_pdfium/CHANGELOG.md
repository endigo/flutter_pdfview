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
