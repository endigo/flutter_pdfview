# flutter_pdfview_rust

**[Documentation](https://endigo.github.io/flutter_pdfview/platforms/web-desktop/)** · **[Live demo](https://endigo.github.io/flutter_pdfview/demo/)**

The web, macOS, Windows and Linux implementation of
[`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview).

Pages are drawn by [hayro](https://github.com/LaurenzV/hayro), a PDF renderer
written in Rust. The viewer around it is a Flutter widget, not a platform view,
so it scrolls, clips and animates like the rest of your app.

## Usage

Depend on `flutter_pdfview`. It includes this package on the web, macOS, Windows
and Linux, so there is nothing to add:

```yaml
dependencies:
  flutter_pdfview: ^2.7.0
```

This package has no API of its own. Import
`package:flutter_pdfview/flutter_pdfview.dart` and use `PDFView` as on Android
and iOS.

## Platforms

| | Engine | Architectures |
|---|---|---|
| macOS | Native library, drawn on background isolates | Apple silicon, Intel |
| Windows | Native library, drawn on background isolates | x64, arm64 |
| Linux | Native library, drawn on background isolates | x64, arm64 (glibc 2.35 or later) |
| Web | WebAssembly in a Web Worker | Any browser Flutter supports |

Flutter 3.44 or later is required. Android and iOS apps contain none of this: they
use the viewers in `flutter_pdfview`. To use this engine on phones as well, add
[`flutter_pdfview_android_rust`](https://pub.dev/packages/flutter_pdfview_android_rust),
[`flutter_pdfview_ios_rust`](https://pub.dev/packages/flutter_pdfview_ios_rust), or both.

**You do not need Rust.** The first desktop build downloads the library for its
platform (about 5 MB) from this repository's GitHub releases and checks it against
the SHA-256 sum published in this package. A file that does not match stops the
build. To compile it yourself instead, install [Rust](https://rustup.rs) and add
this to the `pubspec.yaml` of your app, or of your workspace's root:

```yaml
hooks:
  user_defines:
    flutter_pdfview_rust:
      build_from_source: true
```

### macOS

Apps made with Flutter run in the macOS sandbox. To open `PdfSource.network`
documents, add this to `macos/Runner/DebugProfile.entitlements` and
`macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.network.client</key>
<true/>
```

### Web

- The WebAssembly module is about 6 MB (2.5 MB with gzip). Browsers fetch it when the
  first document opens, not when your app starts.
- `PdfSource.network` is subject to CORS: the server must allow your site to read
  the file.
- With a Content-Security-Policy, allow `script-src 'self' 'wasm-unsafe-eval'`,
  `worker-src 'self'` and `connect-src 'self'`. Network documents, picked files and engine
  files from another origin need more: see
  [Content-Security-Policy](https://endigo.github.io/flutter_pdfview/platforms/web-desktop/#content-security-policy).
- A right click opens the browser's menu. To get the viewer's own menu with *Copy* and
  *Select all*, call `BrowserContextMenu.disableContextMenu()` in your app.
- No special headers are needed. The module does not use `SharedArrayBuffer`.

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
- Blend modes inside isolated or knockout transparency groups may look different
  from other viewers.
- Form fields are drawn but cannot be filled in.
- Text without an embedded font uses the fonts of the system. The web has none: there, letters
  outside the Latin alphabet show as boxes in form fields and notes, and Chinese, Japanese and Korean
  page text without its font stays blank, unless you
  [supply a font](https://endigo.github.io/flutter_pdfview/guides/fonts/).
- In form fields and notes the viewer has to draw itself, Thai can break into lines inside a word.
- Text can be searched and selected only if the document contains it. Scanned pages
  without a text layer have none.
- Text in right-to-left scripts is found in the order the document stores it.
