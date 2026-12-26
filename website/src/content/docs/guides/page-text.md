---
title: Text of a page
description: Read the text of a page with the place of every character, and convert between the screen and the page.
---

`PdfDocument.pageText` reads the text of a page without a viewer, and says where every character
is:

```dart
final PdfDocument document = await PdfDocument.open(source);
try {
  if (document.isTextSupported) {
    final PdfTextPage page = await document.pageText(0);
    debugPrint(page.text);
  }
} finally {
  await document.close();
}
```

A page without text, such as a scan, gives an empty text. Places are in PDF points from the top left
corner of the page as it is shown, the same as in
[`onPageTap`](/guides/gestures/#where-the-tap-was) and [highlights](/guides/annotations/).

| Member of `PdfTextPage` | What it gives |
|---|---|
| `text` | The text, with a line break after each line |
| `boxes` | A `Rect` for each UTF-16 code unit of `text`, empty for what draws nothing |
| `rectsOf(start, end)` | The rectangles of a part of the text, one for each line, for a `PdfHighlight` |
| `characterAt(position)` | The index of the character at a place, or null |
| `wordAt(position)` | The `start` and `end` of the word at a place, or null |

## Highlight what matches

```dart
final PdfTextPage page = await document.pageText(pageIndex);
final List<PdfHighlight> dates = [
  for (final RegExpMatch match in RegExp(r'\d{4}-\d{2}-\d{2}').allMatches(page.text))
    PdfHighlight(
      id: '$pageIndex-${match.start}',
      pageIndex: pageIndex,
      rects: page.rectsOf(match.start, match.end),
    ),
];
```

## The word under a tap

```dart
PDFView(
  source: source,
  onPageTap: (int pageIndex, Offset position) async {
    final PdfTextPage page = await document.pageText(pageIndex);
    final word = page.wordAt(position);
    if (word != null) lookUp(page.text.substring(word.start, word.end));
  },
)
```

## Between the screen and the page

`viewToPage` tells which place on a page is shown at a point of the view, and `pageToView` where in
the view a place on a page is, for example to show a tooltip next to it:

```dart
if (await controller.isPagePositionSupported()) {
  final PdfPagePosition? place = await controller.viewToPage(const Offset(120, 300));
  final Offset? shown = await controller.pageToView(
    const PdfPagePosition(pageIndex: 2, position: Offset(72, 144)),
  );
}
```

Points in the view are logical pixels from its top left corner. `viewToPage` gives null between and
beside pages. `pageToView` also answers for places that are scrolled out of the view. Its answer
changes when the reader scrolls or zooms, which `onDraw` reports.

## Where it is available

| Engine | `pageText` | `viewToPage`, `pageToView` |
|---|---|---|
| Web, macOS, Windows, Linux | ✅ | ✅ |
| `flutter_pdfview_android_rust`, `flutter_pdfview_ios_rust` | ✅ | ✅ |
| iOS, default (PDFKit) | ✅ | ✅ |
| Android, default (`androidx.pdf`) | ✅ on Android 15+, or Android 11+ with the PDF system update | ✅ |
| `flutter_pdfview_android_pdfium` | ❌ | ❌ |

Without support, the methods throw: check `PdfDocument.isSupported()` before you open the document,
then `isTextSupported`, and `isPagePositionSupported()` for the view.

:::note[Android's default engine]
Android does not say where characters are, so the plugin searches the page for each different one.
That takes longer than with the Rust engine, and boxes are rounded to whole points. It stops after 10
seconds on a page: rarer characters then have an empty box, although they draw something, and
`rectsOf` leaves them out.
:::

A PDF stores drawing commands, not paragraphs. The order of the text is therefore a guess in some
documents: columns that were drawn row by row come out row by row.
