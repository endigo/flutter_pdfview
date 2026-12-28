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

- The WebAssembly module is about 6 MB, 2.5 MB with gzip. Browsers fetch it when the first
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
- Large local files stay on disk. The open document stays intact when the file is renamed, replaced or
  deleted. Assets, bytes and everything on the web are held in memory.
- On Android and Linux, a file of 128 MiB or more is read in place. If another program changes it while
  it is open, `onError` reports that once, when the viewer next reads from the file, and `reload()`
  opens the new version. A file in your app's own storage, or on Linux any file of yours on a local
  disk, is copied before the change instead, so the document normally stays intact. It reports the
  change in the same way if that copy fails, or if the system had suspended your app for too long to
  make it. The program that writes waits for that copy, which can take seconds: do it away from the
  main thread, or save to a new file and rename it.
- Windows copies a file of that size when it is opened. Android and Linux do so if another program is
  already writing to it. The copy needs as much free space in the cache folder; without it, the file is
  read into memory.
- On Android and Linux, start a crash reporter for native code before you open a large PDF. Otherwise
  it can report a crash when another program shortens the file, and later large files are copied.
- A search stops after 100,000 matches.
- Blend modes inside isolated or knockout transparency groups may look different from other
  viewers.
- Form fields are drawn but cannot be filled in.
- Text without an embedded font uses the fonts of the system. The web has none: there, letters
  outside the Latin alphabet show as boxes in form fields and notes, and Chinese, Japanese and Korean
  page text without its font stays blank, unless you [supply a font](/guides/fonts/).
- In form fields and notes the viewer has to draw itself, Thai can break into lines inside a word.
- Text can be searched and selected only if the document contains it. Scanned pages without a
  text layer have none.
- Text in right-to-left scripts is found in the order the document stores it.
