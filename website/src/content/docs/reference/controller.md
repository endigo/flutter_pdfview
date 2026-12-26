---
title: PDFViewController
description: Every method of the controller that onViewCreated hands you.
---

`onViewCreated` hands you a `PDFViewController` for the view:

```dart
PDFView(
  source: source,
  onViewCreated: (PDFViewController controller) => _controller = controller,
)
```

| Method | Description | Parameters | Returns |
|:--|:--|:--|:--|
| `getPageCount` | Get total page count | - | `Future<int?>` |
| `getCurrentPage` | Get current page | - | `Future<int?>` |
| `setPage` | Go to/Set page | `int page`, `withAnimation` (optional; animates on the Rust and PDFium engines, web and desktop) | `Future<bool?>` |
| `getCurrentPageSize` | Return the width and height of the loaded page | - | `Future<Size>` |
| `getScreenshot` | Create a PNG of the contents of the PDFView and save to fileName. Returns an empty string on the web, which has no files | `String fileName` | `Future<String>` |
| `getPosition` | Get the position of the top left of the PDF with respect to the origin (top left of PDFView) | - | `Future<Offset>` |
| `getScale` | Get the PDF zoom value, for zooming | - | `Future<double>` |
| `getFitScale` | The zoom value of a fitted page: 1, except with PDFKit, where it changes with rotation | - | `Future<double>` |
| `setPosition` | Set the position of the top left of the PDF with respect to the origin (top left of PDFView) | `Offset position` | `Future<bool>` |
| `setScale` | Set the PDF zoom value, for zooming | `double scale` | `Future<bool>` |
| `setZoomLimits` | Set the minimum, maximum and mid bounds of the zoom limits | `double minZoom, double midZoom, double maxZoom` | `Future<bool>` |
| `unlock` | Reopen the document with a password, for encrypted PDFs ([#274](https://github.com/endigo/flutter_pdfview/issues/274)) | `String password` | `Future<bool>` |
| `reload` | Reload the PDF document in the PDFView | - | `Future<bool>` |
| `getCapabilities` | Available text, outline and page layout features | - | `Future<PdfCapabilities>` |
| `isOutlineSupported` | Whether this platform can read the contents of a document — see [Contents](/guides/outline/) | - | `Future<bool>` |
| `getOutline` | The contents of the document, empty if it has none | - | `Future<List<PdfOutlineEntry>>` |
| `isPagePositionSupported` | Whether `viewToPage` and `pageToView` work here — see [Text of a page](/guides/page-text/#between-the-screen-and-the-page) | - | `Future<bool>` |
| `viewToPage` | The place on a page that is shown at a point of the view, null outside the pages | `Offset offset` | `Future<PdfPagePosition?>` |
| `pageToView` | Where in the view a place on a page is | `PdfPagePosition position` | `Future<Offset?>` |
| `isTextLayerSupported` | Whether this platform can search/select text — see [Text layer](/guides/text-layer/) | - | `Future<bool>` |
| `searchText` | Find every occurrence of a string; activates the first match | `String query, {bool caseSensitive}` | `Future<List<PdfTextMatch>>` |
| `nextMatch` | Activate the next match, wrapping at the end | - | `Future<PdfTextMatch?>` |
| `previousMatch` | Activate the previous match, wrapping at the start | - | `Future<PdfTextMatch?>` |
| `setCurrentMatch` | Activate a match by index | `int index` | `Future<PdfTextMatch?>` |
| `clearSearch` | Clear highlights and forget the last search | - | `Future<void>` |
| `getSelectedText` | The currently selected text, or null | - | `Future<String?>` |
| `getSelectedTextAreas` | Where the selected text is, for a [highlight](/guides/annotations/) | - | `Future<List<PdfTextArea>>` |
| `clearSelection` | Clear the current text selection | - | `Future<void>` |

## Notes

- Page indexes start at zero.
- **Scale:** `getScale` and `setScale` are relative to the fitted page, except with PDFKit on iOS. Use
  `getFitScale` for a fixed zoom: see [Navigating and zooming](/guides/navigation/#zoom-scale).
- **Unsupported features throw.** The text and outline methods throw `UnsupportedError` where
  the engine cannot do them, rather than return an empty result. Check
  `isTextLayerSupported()`, `isOutlineSupported()` or
  [`getCapabilities()`](/guides/reader-controls/#viewer-capabilities) first.
- A controller belongs to one view. After the view is disposed, create no new calls on it.

The [API docs on pub.dev](https://pub.dev/documentation/flutter_pdfview/latest/) describe every
class and parameter.
