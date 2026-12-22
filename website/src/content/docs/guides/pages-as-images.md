---
title: Pages as images
description: Draw PDF pages without a viewer, for thumbnails, covers and document lists.
---

`PdfDocument` opens a document without a `PDFView` and draws its pages into images:

```dart
import 'dart:ui' as ui;

Future<ui.Image?> drawCover(PdfSource source) async {
  final PdfDocument document = await PdfDocument.open(source);
  try {
    // 600 pixels wide, as high as the page needs.
    return await document.render(0, width: 600).image;
  } finally {
    await document.close();
  }
}
```

Show the image with `RawImage`, or save it with `image.toByteData(format: ui.ImageByteFormat.png)`.
It is yours: call `dispose()` when you no longer need it. It stays valid after the document closes.

Every [`PdfSource`](/guides/loading-documents/) works. A `PdfSource.network` document is downloaded first, and reuses a
[`PdfDownloadCache`](/guides/downloads/#the-session-cache).

:::note[Check support first]
`PdfDocument.isSupported()` is `false` with `flutter_pdfview_android_pdfium`, where `open` throws
`PdfDocumentError.unsupported`.
:::

## Size, crop and colors

```dart
final PdfPageRender render = document.render(
  2,
  width: 800,
  crop: const Rect.fromLTWH(0, 0, 595, 200),
  colorMode: PdfColorMode.sepia,
);
final ui.Image? image = await render.image;
```

- **`width` and `height`** are the size of the image in pixels. With one of them, the other follows
  from the shape of the page. With both, the image is the largest that fits inside them: it is never
  stretched or padded, so one side can be smaller than you asked. With neither, one point is one pixel.
- **`crop`** draws only a part of the page, in points from the top left corner of the page as shown.
  `width` and `height` are then the size of that part. It may reach beyond the page, where the image
  has the color of the paper.
- **`colorMode`** is `light` unless you say otherwise. `PdfColorMode.system` follows the brightness
  of the device, not your app's theme.
- **`cancel()`** on what `render` returns stops a render you no longer need. Its `image` is then null,
  as it is when the document closes first.

An image can have at most 8192 pixels on a side and 40 million in all (`PdfDocument.maxImageSide` and
`maxImagePixels`). To draw a page larger than that, draw parts of it with `crop`.

## Thumbnails

`PdfPageThumbnail` draws a page as large as it is laid out, for page previews and grids:

```dart
GridView.builder(
  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160),
  itemCount: document.pageCount,
  itemBuilder: (context, index) => PdfPageThumbnail(document: document, pageIndex: index),
)
```

All of them share one open document. A page that is scrolled away is cancelled, so long documents
scroll fast. Close the document when the grid is gone, for example in `dispose`. `colorMode` follows
your app's theme, `placeholder` shows until the page is drawn, and `errorBuilder` gets a `retry`
callback.

The thumbnail keeps the shape of the page. It is not drawn again for small changes of its size, and
shows the old image until a larger one is ready.

The example app's [`pages_screen.dart`](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/example/lib/src/pages_screen.dart) shows
every page of a document in a grid, and opens the reader at the page you tap.

## Errors and passwords

`open`, and the `image` of a render, fail with a `PdfDocumentException`. Its `error` says why:

| `PdfDocumentError` | Meaning |
|:--|:--|
| `notFound` | The source cannot be read, or the download failed |
| `invalid` | It is not a PDF that can be read |
| `passwordMissing`, `passwordIncorrect` | Open it again with `password:` |
| `unsupported` | The engine cannot do this |
| `invalidArgument` | The document is closed, there is no such page, or the crop or size is not possible |
| `internal` | The engine failed |
