---
title: Highlights and markers
description: Draw highlights and markers over the pages, and keep them in your app.
---

Your app can draw highlights and markers on top of the pages, with every engine:

```dart
PDFView(
  source: source,
  annotations: const <PdfAnnotation>[
    PdfHighlight(id: 'intro', pageIndex: 0, rects: [Rect.fromLTRB(40, 80, 240, 96)]),
    PdfMarker(id: 'question', pageIndex: 0, position: Offset(300, 88), color: Colors.red),
  ],
  // Called instead of onPageTap when the tap is on a mark.
  onAnnotationTap: (PdfAnnotation annotation) => debugPrint(annotation.id),
)
```

Places are in PDF points from the top left corner of the page as it is shown, the same as in
[`onPageTap`](/guides/gestures/#where-the-tap-was). To change the marks, rebuild with another
list; the document stays open. The color mode of the pages does not change the colors of the
marks. On phones and tablets, a tap within 8 points of a mark counts as a tap on it.

## Highlight the selection

Ask for the areas of the reader's selection. A selection across pages gives one area for each
page:

```dart
Future<void> highlightSelection(PDFViewController controller) async {
  final List<PdfTextArea> areas = await controller.getSelectedTextAreas();
  await controller.clearSelection();
  if (!mounted) return;
  setState(() {
    highlights = [
      ...highlights,
      for (final PdfTextArea area in areas)
        PdfHighlight(id: newId(), pageIndex: area.pageIndex, rects: area.rects),
    ];
  });
}
```

This needs a [text layer](/guides/text-layer/); without one it throws `UnsupportedError`.

## Place a marker where the reader taps

```dart
PDFView(
  source: source,
  annotations: markers,
  onPageTap: (int pageIndex, Offset position) => setState(() {
    markers = [...markers, PdfMarker(id: newId(), pageIndex: pageIndex, position: position)];
  }),
)
```

## Saving them

:::caution[The marks are not saved in the PDF]
Your app keeps them. Other PDF apps do not see them.
:::

`annotation.toMap()` gives a map you can store as JSON, and `PdfAnnotation.fromMap()` reads it
back. The example app's [`annotate_screen.dart`](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/example/lib/src/annotate_screen.dart) shows all of
this together.
