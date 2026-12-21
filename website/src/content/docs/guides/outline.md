---
title: Contents (outline)
description: Read a document's table of contents and jump to its entries.
---

`getOutline()` returns the bookmarks of the document as a tree:

```dart
Future<void> printContents(PDFViewController controller) async {
  if (!await controller.isOutlineSupported()) return;
  for (final PdfOutlineEntry entry in await controller.getOutline()) {
    debugPrint('${entry.title}: page ${entry.pageIndex}, ${entry.children.length} below it');
  }
}

Future<void> goTo(PDFViewController controller, PdfOutlineEntry entry) async {
  final int? page = entry.pageIndex;
  if (page != null) await controller.setPage(page);
}
```

Call it after `onRender`. An empty list means that the document has no outline.

- On Android's default engine, which cannot read outlines, `isOutlineSupported()` is `false`
  and `getOutline()` throws `UnsupportedError`.
- `pageIndex` is null for a heading that only groups its `children`, and for a web link,
  which has a `uri`.
- `target` is the place on the page, if the document names one, in the same coordinates as
  [`onPageTap`](/guides/gestures/#where-the-tap-was). The PDFium engine gives neither `uri`
  nor `target`.
- A very large outline is cut short, after 10,000 entries with PDFium and 100,000 with the Rust
  engine.

The example app's [`contents_panel.dart`](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/example/lib/src/contents_panel.dart) shows the tree in a
sheet.
