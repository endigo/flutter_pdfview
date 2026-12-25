---
title: Text layer
description: Search with highlights, text selection, and control over copying.
---

Text selection ([#285](https://github.com/endigo/flutter_pdfview/issues/285)), find-in-document ([#137](https://github.com/endigo/flutter_pdfview/issues/137)) and
blocking copy ([#108](https://github.com/endigo/flutter_pdfview/issues/108)) all need the document's text layer.

## Where it is available

| Engine | Text layer |
|---|---|
| iOS, web, macOS, Windows, Linux | ✅ |
| Android, `flutter_pdfview_android_rust` | ✅ on every supported version |
| Android, default (`androidx.pdf`) | ✅ on Android 15+, or Android 11+ with the PDF system update (SDK extension 13); ❌ on Android 9–10 |
| Android, `flutter_pdfview_android_pdfium` | ❌ |

Scanned pages without text have nothing to find, on any engine.

## Always check support first

The query methods throw `UnsupportedError` where there is no text layer, on purpose:
returning an empty list would look the same as "this document contains no matches", and apps
would ship broken search without noticing. `clearSearch` and `clearSelection` clear the
search and the selection where there is a text layer, and do nothing without one: a missing
text layer never makes them throw.

```dart
if (await controller.isTextLayerSupported()) {
  final List<PdfTextMatch> matches = await controller.searchText('invoice');
  // The first match is already highlighted and scrolled into view.
  for (final PdfTextMatch match in matches) {
    debugPrint('match ${match.matchIndex} on page ${match.pageIndex}: ${match.text}');
  }
  await controller.nextMatch();     // wraps at the end
  await controller.clearSearch();
} else {
  // Hide the search UI rather than calling and catching.
}
```

`previousMatch()` and `setCurrentMatch(index)` move between matches too. On Android, a search is
case-insensitive in the renderer; `caseSensitive: true` filters those hits against the page
text.

## Following the search and the selection

```dart
PDFView(
  source: source,
  onSearchResultChanged: (int index, int total) => ..., // index is -1 when cleared
  onTextSelectionChanged: (String? text) => ...,        // null when cleared
)
```

`getSelectedText()` returns the selection, and `getSelectedTextAreas()` where it is on the
page, for [a highlight](/guides/annotations/#highlight-the-selection).

## Your own actions for selected text

Add your own actions to the menu of selected text. They come after Copy and Select all:

```dart
PDFView(
  source: source,
  selectionActions: [
    PdfSelectionAction(
      title: 'Highlight',
      onPressed: (PdfSelection selection) => addHighlights(selection.areas),
    ),
    PdfSelectionAction(
      title: 'Define',
      onPressed: (PdfSelection selection) => define(selection.text),
    ),
  ],
)
```

An action gets the selected text and [where it is](/guides/annotations/#highlight-the-selection). The actions
also show with `enableCopy: false`, so your app decides what they do with the text. They need a text
layer. In a browser, a right click opens the browser's own menu unless your app
[turns that off](/platforms/web-desktop/).

To read the text of a whole page, see [Text of a page](/guides/page-text/).

## Stopping text from leaving the document

```dart
PDFView(
  source: source,
  enableTextSelection: false, // no long-press selection
  enableCopy: false,          // no copy / share / look-up in the edit menu
)
```

Both update at runtime without reopening the document. `enableCopy` needs a selection to
suppress, so `enableTextSelection: false` disables copying too. On Android's default engine,
`enableCopy: false` removes Copy, Copy link and the smart actions from the selection menu.
With `flutter_pdfview_android_pdfium` both settings have no effect.

:::note
Neither setting prevents screenshots, nor a user extracting text from a copy of the file
obtained elsewhere.
:::
