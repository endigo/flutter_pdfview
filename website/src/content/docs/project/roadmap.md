---
title: Roadmap
description: What may come next in flutter_pdfview.
---

These are plans, not promises: there are no dates, and the order can change. The
[changelog](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/CHANGELOG.md)
lists what has shipped. If you need something here, or something that is missing,
[open an issue](https://github.com/endigo/flutter_pdfview/issues) and describe what you are
building.

## 1. Remote documents

Show the first pages of a large PDF before all of it is downloaded, for servers that can send parts
of a file.

## 2. Editing, as an option

Notes, drawing and image stamps, if enough people need them. Saving them into the PDF, filling in
forms and signing need code that writes PDFs. That would probably be a separate package, so that
apps that only show PDFs stay small.

## One engine everywhere

The [Rust engine](/project/architecture/) already draws the pages on the web and desktop, and is
opt-in on Android and iOS. We want it to work the same on every platform, so that a feature works
everywhere at once:

- Correct shaping of Hindi and Thai in form fields

On Android it already opens and draws documents faster than PDFium in our
[measurements](/platforms/android/#speed-memory-and-size), so the PDFium package is
[deprecated](/platforms/android/#moving-from-the-pdfium-package) and will not get new features.

In the long term the Rust engine could become the default on phones too, if it does as well there. It
makes an app larger, so the system's renderers would stay available.

## Smaller improvements

- Horizontal paging on the default Android engine, once `androidx.pdf` supports it
- Smoother zooming and page changes
- More integration tests and device coverage
