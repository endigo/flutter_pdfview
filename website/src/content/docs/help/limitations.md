---
title: Limitations
description: What flutter_pdfview does not do.
---

- **Nothing is written into the PDF.** [Highlights and markers](/guides/annotations/) are drawn
  on top and kept by your app, and annotations already in the document cannot be edited.
  [Forms](/help/forms/) display, but values cannot be entered or saved.
- **PDF only.**
- **The viewer has no controls of its own.** Place
  [the scrubber and zoom presets](/guides/reader-controls/) where they fit your app.
- **Android's default engine** scrolls vertically only, has no right-to-left mode and cannot read
  outlines. Its text layer and password support need Android 15, or Android 11+ with the PDF
  system update. See [Android engines](/platforms/android/).
- **The PDFium engine** has no text layer, no two-page mode and no
  [pages as images](/guides/pages-as-images/). With `animatePageChanges: false`, a zoomed page is
  dragged into the next one.
- **[Pages as images](/guides/pages-as-images/)** have at most 8,192 pixels on a side and 16,777,216
  in all. Draw larger pages in parts.
- **iOS, right-to-left pairs of pages with different sizes:** PDFKit draws them in the wrong
  places when they scroll vertically, or with `animatePageChanges: false`.
- **Platform views:** some Flutter effects do not apply to the native viewer on iOS
  ([details](/platforms/ios/#flutter-effects-over-the-viewer)).
- **Web and desktop:** see [the renderer's limitations](/platforms/web-desktop/#limitations).

See the [Roadmap](/project/roadmap/) for what may come next.
