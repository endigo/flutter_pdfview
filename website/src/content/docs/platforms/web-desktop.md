---
title: Web and desktop
description: The Rust renderer on the web, macOS, Windows and Linux.
---

On the web, macOS, Windows and Linux, `flutter_pdfview` uses
[`flutter_pdfview_rust`](https://pub.dev/packages/flutter_pdfview_rust), which it already
depends on. Pages are drawn by [hayro](https://github.com/LaurenzV/hayro), a PDF renderer
written in Rust, off the UI thread: on background isolates on desktop, in a Web Worker in the
browser. You do not need Rust to build your app, and mobile apps do not contain the renderer,
unless an Android app [opts in](/platforms/android/).

:::tip[Try it]
The [live demo](/demo/) is the example app built for the web with this renderer.
:::

| | Supported systems |
|---|---|
| macOS | Apple silicon and Intel |
| Windows | x64 and Arm64 |
| Linux | x64 and arm64, glibc 2.35 or later |
| Web | Browsers that Flutter supports |

Flutter 3.44 or later is required.

## A Flutter widget

The viewer has what desktop users expect: wheel and trackpad scrolling, zoom with Ctrl or Cmd
and the wheel, text selection with the mouse, a right-click menu, and keyboard shortcuts for
paging, zoom, select all and copy. Shortcuts work once the user has clicked in the document. On
touch screens a long press selects a word and shows handles and a menu.

It is an ordinary Flutter widget, not a platform view, so `ColorFiltered`, clipping and other
effects apply to it.

## Desktop

The renderer adds about 6 MB per architecture to a macOS app. The first build downloads it for
its platform (about 5 MB) from this repository's GitHub releases and checks it against the
SHA-256 sum published in the package. A file that does not match stops the build. To compile it
yourself instead, install [Rust](https://rustup.rs) and add this to the `pubspec.yaml` of your
app, or of your workspace's root:

```yaml title="pubspec.yaml"
hooks:
  user_defines:
    flutter_pdfview_rust:
      build_from_source: true
```

**macOS:** to open `PdfSource.network` documents, allow outgoing connections in the app sandbox
([setup](/start/installation/#platform-setup)).

## Web

- The WebAssembly module is 5 MB, about 2 MB with gzip. Browsers fetch it when the first
  document opens, not when your app starts.
- `PdfSource.network` is subject to CORS: the server must allow your site to read the file.
- To open a file the user picks, see
  [Files the user picks in a browser](/guides/loading-documents/#files-the-user-picks-in-a-browser).
- With a Content-Security-Policy, see [below](#content-security-policy).
- A right click opens the browser's menu. To get the viewer's own menu with *Copy* and
  *Select all*, call `BrowserContextMenu.disableContextMenu()` in your app.
- No special headers are needed. The module does not use `SharedArrayBuffer`.
- Apps built with `flutter build web` and `flutter build web --wasm` both work.
- `getScreenshot` returns an empty string, as there are no files. To get a picture of a page, use
  [`PdfDocument.render`](/guides/pages-as-images/).

### Content-Security-Policy

With a Content-Security-Policy, the renderer needs:

- `script-src 'self' 'wasm-unsafe-eval'` to compile the WebAssembly module.
- `worker-src 'self'` to start its worker.
- `connect-src 'self'` so the worker can fetch the WebAssembly module. Add the origins of
  the servers `PdfSource.network` downloads from, and `blob:` to open
  [files the user picks](/guides/loading-documents/#files-the-user-picks-in-a-browser).

When the engine's files come from another origin, `connect-src` must allow that origin,
`worker-src` must also allow `blob:`, because the worker then starts from a `blob:` URL,
and the server must allow your site to read both `pdf_worker.js` and the `.wasm` file (CORS).
The same `blob:` fallback happens when the page sends a `Cross-Origin-Embedder-Policy`
header but the `.js` files do not.

## Limitations

- PDFs can be up to 1 GiB, or 512 MiB on 32-bit Android and the web.
- Large local files stay on disk. The open document normally stays intact when the file changes or is
  deleted. If the original bytes cannot be kept, for example because the disk is full, the document
  reports an error instead. Assets, bytes and everything on the web are held in memory.
- On Linux, a file of 128 MB or more is read in place where the file system allows it. A program that
  writes to the file while it is open waits until the engine has copied it. Save to a new file and
  rename it to avoid the wait. On Android, Linux and Windows, files from 128 MiB need as much free space in the
  cache folder; without it, the file is read into memory.
- A search stops after 100,000 matches.
- Blend modes inside isolated or knockout transparency groups may look different from other
  viewers.
- Form fields are drawn but cannot be filled in.
- Text without an embedded font uses the fonts of the system. The web has none: there, letters
  outside the Latin alphabet show as boxes in form fields and notes, and Chinese, Japanese and Korean
  page text without its font stays blank.
- In form fields and notes the viewer has to draw itself, Hindi and Thai are not fully shaped.
- Text can be searched and selected only if the document contains it. Scanned pages without a
  text layer have none.
- Text in right-to-left scripts is found in the order the document stores it.
