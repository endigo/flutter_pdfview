---
title: Roadmap
description: What may come next in flutter_pdfview.
---

These are plans, not promises: there are no dates, and the order can change. The
[changelog](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/CHANGELOG.md)
lists what has shipped. If you need something here, or something that is missing,
[open an issue](https://github.com/endigo/flutter_pdfview/issues) and describe what you are
building.

## 1. More ways to work with a page

- Convert between places on the screen and places on a page
- Text of a whole page, with the position of each part
- Your own actions for selected text
- Your own Flutter widgets placed on pages

[Highlights, markers](/guides/annotations/), [page taps](/guides/gestures/#where-the-tap-was) and
[pages as images](/guides/pages-as-images/) are the first part of this.

## 2. Large documents

Measure first: the time until the first page is sharp, jumps, zooming, dropped frames, memory and
app size. The results decide what to improve, and whether loading only parts of a remote file is
worth adding.

## 3. Editing, as an option

Notes, drawing and image stamps, if enough people need them. Saving them into the PDF, filling in
forms and signing need code that writes PDFs. That would probably be a separate package, so that
apps that only show PDFs stay small.

## One engine everywhere

The [Rust engine](/project/architecture/) already draws the pages on the web and desktop, and is
opt-in on Android. We want it to work the same on every platform, so that a feature works
everywhere at once:

- Faster scans and zooming
- A larger set of test PDFs, compared with the renderers of Android and iOS
- An opt-in package for iOS

In the long term it could become the default on phones too, if it does as well there. It makes an
app larger, so the system's renderers would stay available.

## Smaller improvements

- Horizontal paging on the default Android engine, once `androidx.pdf` supports it
- Smoother zooming and page changes
- More integration tests and device coverage
