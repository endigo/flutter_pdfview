---
title: Colors and spacing
description: Dark and sepia pages, background color, page alignment and the gap between pages.
---

## Color mode

`colorMode` themes page content and the gutter on every platform:

| Value | Pages |
|---|---|
| `PdfColorMode.system` (default) | Follow the app `Theme` brightness |
| `PdfColorMode.light` | As printed |
| `PdfColorMode.dark` | Light text on dark pages |
| `PdfColorMode.sepia` | Black on warm paper |

Dark mode uses a luminance-preserving inversion: hues are kept, so photos do not become pure
negatives. Changes apply without reopening the document.

`system` follows the `Theme` from `package:material_ui`, or the platform brightness when
there is no `Theme`. An app still on the deprecated `package:flutter/material.dart` has a
different `Theme` type, so `system` follows the platform brightness there: pass `light` or
`dark` yourself to follow such an app's theme.

:::tip
Use `colorMode` rather than wrapping the view in `ColorFiltered`, which
[has no effect on iOS](/platforms/ios/#flutter-effects-over-the-viewer).
:::

## Background color

`backgroundColor` colors the space around the pages, and can change at runtime together with
`colorMode`. Setting it back to `null` after a color leaves the previous color on screen.

## Page alignment

`pageAlignment` places a document that is **shorter than the view**. The default
`PageAlignment.center` matches PDFKit and the 1.x Android viewer. Use `PageAlignment.top` to
keep free space below the page, as single-page documents usually want
([#250](https://github.com/endigo/flutter_pdfview/issues/250), [#272](https://github.com/endigo/flutter_pdfview/issues/272)):

```dart
PDFView(
  source: source,
  pageAlignment: PageAlignment.top,
  backgroundColor: Colors.grey.shade200,
)
```

## Spacing between pages

- `autoSpacing` (default `true`) adds gaps between pages. It does not change the initial zoom
  or `fitPolicy`. Like `spacing`, it is read when the view is created.
- `spacing` sets that gap: points on iOS, logical pixels elsewhere. `null` keeps each
  platform's default: Android's own gap on the default engine, 0 (8 with top alignment) on
  PDFium, 4 (8 with top alignment) on iOS, 8 on the web and desktop. It is read when the view is
  created; remount the view to change it.
- `showScrollIndicators` shows scroll bars. iOS ignores it while it turns pages sideways
  (`pageFling` with `swipeHorizontal`).
