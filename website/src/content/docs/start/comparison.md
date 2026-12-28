---
title: Compared with other packages
description: How flutter_pdfview compares with pdfx, pdfrx, dart_pdf_editor, Syncfusion, Nutrient and Apryse, and when to choose each.
tableOfContents: false
head:
  - tag: style
    content: ':root { --sl-content-width: 90rem; }'
---

There are several good PDF packages for Flutter, and they aim at different things. This page is
written by the maintainers of `flutter_pdfview`, from the public documentation of each package.
It was last checked on **December 22, 2026**. If something is out of date,
[tell us](https://github.com/endigo/flutter_pdfview/issues) or edit this page.

## Which one to choose

- **flutter_pdfview** to show and read PDFs with a small app on phones: it uses the renderer of
  the system there, and one widget covers six platforms.
- **[pdfx](https://pub.dev/packages/pdfx)** to show PDFs or turn pages into images on older Flutter
  versions.
- **[pdfrx](https://pub.dev/packages/pdfrx)** to download only the parts of a file that are shown, or to rearrange
  and combine PDFs.
- **[dart_pdf_editor](https://pub.dev/packages/dart_pdf_editor)** for a free editor: notes, drawing,
  forms and signatures that are saved in the PDF, with a ready-made interface.
- **[Syncfusion PDF Viewer](https://pub.dev/packages/syncfusion_flutter_pdfviewer)**,
  **[Nutrient](https://pub.dev/packages/nutrient_flutter)** (formerly PSPDFKit) or
  **[Apryse](https://pub.dev/packages/pdftron_flutter)** (formerly PDFTron) for a commercial product
  with forms and markup, if its license suits you.

## At a glance

| | flutter_pdfview | pdfx | pdfrx | dart_pdf_editor | Syncfusion | Nutrient | Apryse |
|---|---|---|---|---|---|---|---|
| Version checked | 2.10.0 | 2.11.1 | 3.8.1 | 16.6.0 | 36.1.28 | 6.1.0 | 1.0.1-63 |
| License | MIT | MIT | MIT | Apache 2.0 | Paid, or free [community license](https://www.syncfusion.com/products/communitylicense) if you qualify | Paid | Paid |
| Minimum Flutter | 3.44 | 3.29 | 3.50 | 3.47 | 3.44 | 3.44.6 | 1.12 |
| Android, iOS | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Web | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| macOS, Windows | ✅ | ✅ | ✅ | ✅ | ✅ | — | — |
| Linux | ✅ | — | ✅ | ✅ | ✅ | — | — |
| Renderer on phones | The system's; [Rust](/platforms/android/) opt-in on Android, [Rust](/platforms/ios/#the-rust-engine) on iOS | The system's | PDFium, bundled; [CoreGraphics](https://pub.dev/packages/pdfrx_coregraphics) opt-in on iOS | Its own, in Dart | See its docs | Its own SDK | Its own SDK |

## Features

**—** means that we did not find it in the package's documentation. It may still be possible with
your own code. **Some engines** means that it depends on the platform or the Android engine; the
link has the details.

| | flutter_pdfview | pdfx | pdfrx | dart_pdf_editor | Syncfusion | Nutrient | Apryse |
|---|---|---|---|---|---|---|---|
| Text search | ✅ [some engines](/guides/text-layer/) | — | ✅ | ✅ | ✅ | ✅ | ✅ |
| Outline (contents) | ✅ [some engines](/guides/outline/) | — | ✅ | ✅ | ✅ | ✅ | ✅ |
| Password-protected files | ✅ [some engines](/platforms/android/#compared) | Web only | ✅ | ✅ | ✅ | ✅ | ✅ |
| Two pages side by side | ✅ [some engines](/guides/page-layout/) | — | ✅ | ✅ | — | ✅ | ✅ |
| Dark pages | ✅ and sepia | — | ✅ | ✅ | — | ✅ | — |
| Highlights | ✅ [drawn on top](/guides/annotations/) | With a page builder | With page overlays | ✅ in the PDF | ✅ in the PDF | ✅ in the PDF | ✅ in the PDF |
| Your own widgets on a page | ✅ [some engines](/guides/page-widgets/) | With a page builder | ✅ | ✅ | — | — | — |
| Render one page to an image | ✅ [some engines](/guides/pages-as-images/) | ✅ | ✅ | ✅ | — | — | ✅ |
| Text of a whole page | ✅ [some engines](/guides/page-text/) | — | ✅ | ✅ | With [another package](https://pub.dev/packages/syncfusion_flutter_pdf) | — | — |
| Fill in forms | ❌ | — | — | ✅ | ✅ | ✅ | ✅ |
| Save changes into the PDF | ❌ | — | Pages only: reorder, combine, rotate | ✅ | ✅ | ✅ | ✅ |
| Pages show before the whole file is downloaded | ✅ opt-in, [some engines](/guides/downloads/#show-pages-while-the-document-downloads) | — | ✅ opt-in | ✅ | — | — | — |

Speed is not compared here, because we have not measured these packages against each other. The
Android engines of `flutter_pdfview` are measured in
[Speed, memory and size](/platforms/android/#speed-memory-and-size).

## Related packages

These are not viewers, or build on one:

- [pdf](https://pub.dev/packages/pdf) creates PDFs and [printing](https://pub.dev/packages/printing)
  prints them. Show the result with `PdfSource.bytes`.
- [flutter_cached_pdfview](https://pub.dev/packages/flutter_cached_pdfview) builds on
  `flutter_pdfview` 1.x for Android and iOS, and keeps downloaded files. `flutter_pdfview` itself can
  [reuse downloads while the app runs](/guides/downloads/#the-session-cache), and
  [keep them after a restart](/guides/downloads/#keep-documents-after-an-app-restart) too.
- [pdf_manipulator](https://pub.dev/packages/pdf_manipulator) merges, splits, signs and encrypts
  PDFs.

## What flutter_pdfview does not do

See [Limitations](/help/limitations/) for the full list, and the [Roadmap](/project/roadmap/) for
what we would like to add.
