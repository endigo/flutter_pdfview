---
title: Reader controls
description: A page scrubber, zoom presets, saved reading state, and the features each engine offers.
---

flutter_pdfview 2.4 adds small building blocks for reader apps. Place them where they fit your
app; the viewer has no controls of its own.

## Page scrubber and zoom presets

`PdfPageScrubber`, inside a Material surface, previews a page number while dragging and jumps
once on release. `PdfZoomPresets` offers percentages of a reference scale. A fitted page has
scale 1, except with PDFKit on iOS, where rotating or resizing the view changes it. `getFitScale()` tells
it at the moment it is asked, so multiply by it when a preset is chosen.

```dart
PdfPageScrubber(
  page: _page,
  pageCount: _pages,
  onPageSelected: (page) => _controller?.setPage(page),
)

PdfZoomPresets(
  factors: const [1.0, 1.5, 2.0],
  onSelected: (factor) async =>
      _controller?.setScale(factor * await _controller!.getFitScale()),
)
```

## Saved reading state

`PdfReadingState` holds the last page, personal bookmarks and display choices. Use one record
per user and document in your own store, and restore it before building the viewer. Page
indexes start at zero, and `progress(pageCount)` includes the current page, so the last page
reports 1.

```dart
// Restore from a JSON-compatible map. Use PdfReadingState() for a new book.
var reading = PdfReadingState.fromMap(saved);
final display = reading.preferences;

PDFView(
  source: source,
  defaultPage: reading.page,
  colorMode: display.colorMode,
  pageMode: display.pageMode,
  fitPolicy: display.fitPolicy,
  swipeHorizontal: display.horizontal,
  rtl: display.rtl,
  onPageChanged: (page, total) {
    if (page == null) return;
    reading = reading.copyWith(page: page);
    save(reading.toMap());
  },
)

// In a bookmark button handler
reading = reading.toggleBookmark();
save(reading.toMap());
```

The [example reader](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/example/lib/src/reader_screen.dart) uses all three APIs. Its
[home screen](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/example/lib/src/home_screen.dart) saves the bundled books with `shared_preferences`; the
plugin has no dependency on that store.

## Viewer capabilities

Ask the controller what the engine on this device can do, and offer only those controls:

```dart
onViewCreated: (controller) async {
  final PdfCapabilities caps = await controller.getCapabilities();
  if (!mounted) return;
  setState(() {
    _showSearch = caps.supportsSearch;
    _showContents = caps.supportsOutline;
    _showTwoPages = caps.supportsDoublePage;
  });
},
```

The flags are `supportsSearch`, `supportsSelection`, `supportsOutline`,
`supportsPagePositions`, `supportsHorizontalPaging`, `supportsDoublePage` and `supportsRtl`. They describe the engine,
not the document: a document can still have no outline or searchable text.
