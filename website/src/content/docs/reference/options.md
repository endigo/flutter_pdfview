---
title: PDFView options
description: Every PDFView parameter, which engines support it, and its default.
---

With `flutter_pdfview_android_rust`, Android matches the *Web and desktop* column. With
`flutter_pdfview_ios_rust`, so does iOS.

| Name | Android (default) | Android ([PDFium](/platforms/android/)) | iOS | [Web and desktop](/platforms/web-desktop/) | Default |
|:-----|:-----:|:-----:|:-----:|:-----:|:-----:|
| defaultPage | ✅ | ✅ | ✅ | ✅ | `0` |
| onViewCreated | ✅ | ✅ | ✅ | ✅ | `null` |
| onRender | ✅ | ✅ | ✅ | ✅ | `null` |
| onPageChanged | ✅ | ✅ | ✅ | ✅ | `null` |
| onLoadComplete | ✅ | ✅ | ✅ | ✅ | `null` |
| onDraw | ✅ | ✅ | ✅ | ✅ | `null` |
| onTap | ✅ | ✅ | ✅ | ✅ | `null` |
| onPageTap | ✅ | ✅ | ✅ | ✅ | `null` |
| annotations | ✅ | ✅ | ✅ | ✅ | none |
| onAnnotationTap | ✅ | ✅ | ✅ | ✅ | `null` |
| onTextSelectionChanged | ✅¹ | ❌ | ✅ | ✅ | `null` |
| onSearchResultChanged | ✅¹ | ❌ | ✅ | ✅ | `null` |
| enableTextSelection | ✅¹ | ❌ | ✅ | ✅ | `true` |
| enableCopy | ✅¹ | ❌ | ✅ | ✅ | `true` |
| selectionActions | ✅¹ | ❌ | ✅ | ✅ | none |
| pageWidgetsBuilder | ❌ | ❌ | ❌ | ✅ | `null` |
| onError | ✅ | ✅ | ✅ | ✅ | `null` |
| onPageError | ✅ | ✅ | ❌ | ✅ | `null` |
| onPasswordRequired | ✅¹ | ✅ | ✅ | ✅ | `null` |
| onLinkHandler | ✅ | ✅ | ✅ | ✅ | `null` |
| gestureRecognizers | ✅ | ✅ | ✅ | ✅ | `null` |
| source | ✅ | ✅ | ✅ | ✅ |  |
| filePath / pdfData | ✅ | ✅ | ✅ | ✅ |  |
| onDownloadProgress | ✅ | ✅ | ✅ | ✅ | `null` |
| loadingBuilder | ✅ | ✅ | ✅ | ✅ | `null` |
| errorBuilder | ✅ | ✅ | ✅ | ✅ | `null` |
| placeholder | ✅ | ✅ | ✅ | ✅ | empty box |
| fitPolicy | ✅ | ✅ | ✅ | ✅ | `FitPolicy.WIDTH` |
| pageAlignment* | ✅ | ✅ | ✅ | ✅ | `PageAlignment.center` |
| enableSwipe | ✅ | ✅ | ✅ | ✅ | `true` |
| enableDoubleTap | ✅ | ✅ | ✅ | ✅ | `true` |
| swipeHorizontal | ❌ | ✅ | ✅ | ✅ | `false` |
| pageMode | ✅ | ❌ | ✅ | ✅ | `PdfPageMode.single` |
| rtl | ❌ | ❌ | ✅ | ✅ | `false` |
| animatePageChanges | ❌ | ✅ | ✅ | ✅ | `true` |
| password | ✅¹ | ✅ | ✅ | ✅ | `null` |
| colorMode | ✅ | ✅ | ✅ | ✅ | `PdfColorMode.system` |
| autoSpacing* | ✅ | ✅ | ✅ | ✅ | `true` |
| spacing* | ✅ | ✅ | ✅ | ✅ | `null` |
| pageFling | ❌ | ✅ | ✅ | ✅ | `true` |
| pageSnap | ❌ | ✅ | ❌ | ✅ | `true` |
| preventLinkNavigation | ✅ | ✅ | ✅ | ✅ | `false` |
| backgroundColor | ✅ | ✅ | ✅ | ✅ | `null` |
| minZoom | ✅ | ✅ | ✅ | ✅ | 1.0 |
| maxZoom | ✅ | ✅ | ✅ | ✅ | 4.0 |
| showScrollIndicators* | ✅ | ✅ | ✅ | ✅ | `false` |
| enableAntialiasing | ❌ | ✅ | ❌ | ❌ | `true` |
| useBestQuality | ❌ | ✅ | ❌ | ❌ | `true` |
| enableRenderDuringScale | ❌ | ✅ | ❌ | ❌ | `true` |
| thumbnailRatio* | ❌ | ✅ | ❌ | ❌ | 0.8 |


¹ Needs Android 15, or Android 11+ with the PDF system update (S extension 13). On older devices
text queries throw `UnsupportedError` and a password-protected file reports `onError` instead;
check `isTextLayerSupported()`.

\* See the notes below.

## Notes

- **Sources:** give exactly one of `source`, `filePath` and `pdfData`. See
  [Loading documents](/guides/loading-documents/). `placeholder` shows while a
  `PdfSource.network` document downloads; `loadingBuilder` and `errorBuilder` are described in
  [Downloads and caching](/guides/downloads/).
- **Text:** `enableTextSelection` and `enableCopy` work everywhere except with the PDFium
  engine, which has no text layer. See [Text layer](/guides/text-layer/).
- **Layout:** `pageMode`, `rtl` and `animatePageChanges` are explained in
  [Page layout](/guides/page-layout/). An engine that cannot do `pageMode` or `rtl` ignores it
  and says so once in the log.
- **Android's default engine** scrolls vertically only: `swipeHorizontal`, `pageFling` and
  `pageSnap` need [another engine](/platforms/android/). `enableAntialiasing`,
  `useBestQuality`, `enableRenderDuringScale` and `thumbnailRatio` are PDFium settings,
  ignored by every other engine.
- **Colors:** `colorMode`, `backgroundColor`, `pageAlignment`, `autoSpacing`, `spacing` and
  `showScrollIndicators` are described in [Colors and spacing](/guides/appearance/).
- **Taps:** `onTap`, `onPageTap`, `enableDoubleTap` and `gestureRecognizers` are described in
  [Taps and gestures](/guides/gestures/).
- **Passwords:** `password` can change after the first build; the document is reopened in place.
  See [Passwords](/guides/passwords/).
- **Zoom:** `minZoom` and `maxZoom` are relative to the fitted page. See
  [Navigating and zooming](/guides/navigation/#zoom-scale).

### Changing options while the document is open

Most options apply on rebuild without reopening the document. These are read only when the view
is created, so give the `PDFView` a new `Key` to change them: `defaultPage`, `fitPolicy`,
`swipeHorizontal`, `autoSpacing`, `spacing`, `showScrollIndicators`, `enableAntialiasing`,
`useBestQuality`, `enableRenderDuringScale` and `thumbnailRatio`.

A new `source` recreates the viewer underneath the same `PDFView`: the old controller is
disposed, and `onViewCreated` hands you a new one. Keep that one, not the controller of the
previous document.

## Without a viewer

[Pages as images](/guides/pages-as-images/) work on Android's default engine, iOS, the web, desktop
and with `flutter_pdfview_android_rust` or `flutter_pdfview_ios_rust`, but not with the PDFium engine.

| `PdfDocument` | Default |
|:-----|:-----|
| `open(source, password:)` | no password |
| `render(pageIndex, width:, height:)` | one pixel per point |
| `render(pageIndex, crop:)` | the whole page |
| `render(pageIndex, colorMode:)` | `PdfColorMode.light` |

| `PdfPageThumbnail` | Default |
|:-----|:-----|
| `document`, `pageIndex` | required |
| `colorMode` | `PdfColorMode.system`, which follows your app's theme |
| `placeholder` | an empty page |
| `errorBuilder` | keeps the old image, or the placeholder if there is none |
