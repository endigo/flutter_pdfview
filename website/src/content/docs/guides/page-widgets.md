---
title: Widgets on pages
description: Place your own Flutter widgets, such as form fields and buttons, on the pages of a PDF.
---

`pageWidgetsBuilder` puts Flutter widgets at places on a page. They move and zoom with it:

```dart
PDFView(
  source: source,
  pageWidgetsBuilder: (BuildContext context, int pageIndex) => [
    if (pageIndex == 0)
      PdfPageWidget(
        // In PDF points from the top left corner of the page as shown.
        rect: const Rect.fromLTWH(72, 140, 300, 56),
        child: TextField(controller: _name),
      ),
  ],
)
```

:::caution[Rust engine only]
This works on the web, macOS, Windows and Linux, and on phones with
[`flutter_pdfview_android_rust`](/platforms/android/) or
[`flutter_pdfview_ios_rust`](/platforms/ios/#the-rust-engine). The system's viewers on Android and
iOS ignore the builder. Check `PDFView.arePageWidgetsSupported()` first.
:::

- The builder is called only for pages on or near the screen, and again when the `PDFView` rebuilds.
- A drag or pinch that starts on a widget still scrolls or zooms the document, unless the widget
  uses that gesture itself. If the `PDFView` is inside a list, a pinch along the direction of the list
  always zooms the document.
- A widget keeps its state while its page is near the screen. Keep what the reader enters in your
  app, for example in a `TextEditingController`.
- With `scalesWithPage: false`, a widget still fills its `rect`, but its text keeps the same size at
  every zoom.
- A field that gets the keyboard is scrolled into view, if the keyboard makes the `PDFView` smaller.
  `Scaffold` does that by default.

The widgets are not part of the PDF: nothing is written into the file. For marks that work with every
engine, use [highlights and markers](/guides/annotations/). The example app's
[`form_screen.dart`](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/example/lib/src/form_screen.dart)
shows a small form.
