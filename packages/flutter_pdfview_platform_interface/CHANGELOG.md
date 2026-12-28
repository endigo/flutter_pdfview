## 1.7.0

For `flutter_pdfview` 2.10.0. Existing implementations need no changes.

- Add `PdfFonts`, `PdfFont` and `PdfScript`, for fonts that the app supplies
- Add `PdfPartialFile`, `PdfPartialDocument`, the optional `PdfPartialDocumentPlatform` and
  `PdfViewCreationParams.partialDocument`, for documents that show while they download

## 1.6.0

For `flutter_pdfview` 2.9.0. Existing implementations need no changes: they report the new features as
unsupported, or ignore them.

- Add `PdfTextPage` and the optional `PdfTextPlatformDocument`, to read the text of a page
- Add `PdfPagePosition` and the optional `PdfCoordinatesPlatformController`, to convert between the view
  and its pages
- Add `PdfViewSettings.selectionActions`, `PdfViewCallbacks.onSelectionAction` and `PdfSelection`
- Add `PdfPageWidget`, `PdfViewCallbacks.pageWidgetsBuilder` and the marker `PdfPageWidgetsPlatform`

## 1.5.1

- Add an example of an implementation, and a link to the [documentation](https://endigo.github.io/flutter_pdfview/project/architecture/)
- No code changes

## 1.5.0

Add `FlutterPdfViewPlatform.openDocument` and `isDocumentSupported`, to draw pages without a
viewer. Existing implementations need no changes: they report it as unsupported.

## 1.4.0

Add the optional `PdfLayoutPlatformController` and `PdfLayoutFeature`, and the optional
`PdfZoomPlatformController` for controllers whose fitted page does not have scale 1. Existing
controllers need no changes.

## 1.3.0

- Add `PdfAnnotation` with `PdfHighlight` and `PdfMarker`, and the setting `annotations`, which is also in
  the runtime diff. An implementation that does not know it can ignore it
- Add `PdfTextArea` and `PdfSelectionPlatformController`, an optional class for controllers that can tell
  where the selected text is. `PdfViewPlatformController` has no new members
- Add `AnnotationTapCallback`

## 1.2.0

- Add `PdfPageMode`, `PdfColorMode.sepia` and the paper color `kPdfSepiaPaper`. A `switch` over
  `PdfColorMode` without a default needs the new value
- Add the settings `pageMode`, `rtl`, `enableDoubleTap` and `animatePageChanges`, which are
  also in the runtime diff. Their defaults keep the old behavior, and an implementation that does not
  know them can ignore them
- Add `PdfViewCallbacks.onPageTap`
- Add `PdfOutlineEntry` and `PdfOutlinePlatformController`, an optional class for controllers that can
  read the outline of a document. `PdfViewPlatformController` has no new members, so existing
  implementations keep compiling

## 1.1.1

- Safely decode numeric/nullable values in `MethodChannelPdfViewController` (`getCurrentPageSize`, `getPosition`, `getScale`, `onDraw`)
- Fix unsupported-platform message typo (`pdfview_flutter` → `flutter_pdfview`)
- Include the legacy `nightMode` key in creation parameters only when explicitly set

## 1.1.0

- Add the text layer to the interface: `PdfTextMatch`, the
  `TextSelectionChangedCallback` / `SearchResultChangedCallback` signatures, the
  `enableTextSelection` / `enableCopy` settings, and the search and selection
  methods on `PdfViewPlatformController`
- Add `PdfViewPlatformController.isTextLayerSupported`, and
  `kPdfTextLayerUnsupportedCode` — the `PlatformException.code` an implementation
  must use when it has no text layer. `MethodChannelPdfViewController` turns it
  into an `UnsupportedError`, so an empty search result always means "searched,
  found nothing" and never "not supported here"
- Document the text-layer contract in the package README (unsupported must throw,
  not return empty)
- Add `PdfViewCreationParams.assetPath`, sent as `assetPath`: a Flutter asset key
  the implementation resolves in the app bundle itself, so asset bytes never
  pass through Dart. `filePath` is now documented as a path or URI (`file:`
  everywhere, `content:` on Android)
- Non-breaking for existing implementations that extend `FlutterPdfViewPlatform`

## 1.0.1

- `PdfViewPlatformController.setPage` accepts optional `withAnimation` (default `false`; Android
  only — iOS ignores it)
- `PdfViewSettings.spacing` — optional inter-page gap (creation-time; not in `updatesMap`)

## 1.0.0

- Initial release, extracted from `flutter_pdfview` 1.5.0.
- Adds `FlutterPdfViewPlatform`, `PdfViewPlatformController`,
  `PdfViewCreationParams`, `PdfViewSettings` and `PdfViewCallbacks`.
- Ships `MethodChannelFlutterPdfView`, the default implementation backed by the
  `plugins.endigo.io/pdfview` platform view and the per-view
  `plugins.endigo.io/pdfview_<id>` method channels. The wire format is unchanged
  from `flutter_pdfview` 1.5.0, so existing native implementations keep working.
- Moves the shared value types (`FitPolicy`, `PageAlignment`, `PdfColorMode`,
  `PDFPasswordFailure`, and the callback signatures) here; `flutter_pdfview`
  re-exports them, so app code needs no changes.
