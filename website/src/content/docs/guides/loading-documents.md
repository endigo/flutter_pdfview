---
title: Loading documents
description: Open PDFs from assets, files, URIs, bytes and URLs with PdfSource.
---

Pass a `PdfSource` as `source`:

| Source | Use it for | How it loads on iOS, and on Android's default and PDFium engines |
|:-------|:-----------|:-------------|
| `PdfSource.asset('assets/a.pdf')` | PDFs shipped with the app | Natively from the app bundle; the bytes never pass through Dart |
| `PdfSource.file(path)` | Files your app downloaded or saved (not on the web) | Natively from disk |
| `PdfSource.uri(uri)` | `file:` URIs, `content:` URIs on Android (file pickers, other apps), and `blob:` URLs on the web | Natively; on the web, read into memory |
| `PdfSource.network(url, headers: ...)` | Documents on a server | Downloaded to a temporary file (to memory on the web), then opened. See [Downloads and caching](/guides/downloads/) |
| `PdfSource.bytes(data)` | Documents you already hold in memory | Copied to the renderer |

```dart
// A URL, with an auth header and a spinner while it downloads.
PDFView(
  source: PdfSource.network(
    Uri.parse('https://example.com/statement.pdf'),
    headers: {'Authorization': 'Bearer $token'},
  ),
  placeholder: const Center(child: CircularProgressIndicator()),
  onError: (error) => showError(error), // network errors and non-2xx statuses too
)

// A document the user picked (a content:// URI on Android).
PDFView(source: PdfSource.uri(pickedUri))
```

:::note[The Rust renderer]
On the web, macOS, Windows, Linux and with `flutter_pdfview_android_rust` or
`flutter_pdfview_ios_rust`, large local files stay
on disk while they are open, and so do Android `content:` URIs, which are first copied to a
temporary file. On every platform, iOS included, a file that the renderer cannot copy or map, for
example because storage is full, is read into memory instead. Assets, bytes and everything on the web are read into memory, and the renderer takes its own copy,
so plan on twice the document's size while they open. For a large document, prefer
`PdfSource.file`.
:::

## Files the user picks in a browser

A browser does not tell your app where a file is, so `PdfSource.file` cannot open it. Give
`PdfSource.uri` an object URL for the file from an `<input type="file">` instead, using
[`package:web`](https://pub.dev/packages/web):

```dart
import 'dart:js_interop';
import 'package:web/web.dart' as web;

// Call this when the user taps a button.
void pickPdf() {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'application/pdf';
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file == null) return;
    final url = web.URL.createObjectURL(file);
    setState(() => _source = PdfSource.uri(Uri.parse(url)));
  }).toJS;
  input.click();
}
```

Call `web.URL.revokeObjectURL` with the URL once you no longer show the document. If a file
picker package gives you the bytes, pass them to `PdfSource.bytes`.

## Tips

- **Prefer file sources over bytes.** PDFKit and Android's default and PDFium engines get
  `PdfSource.bytes` as a copy across the platform channel, and Android then writes it to a file
  anyway, because the renderer needs one. The Rust renderer normally keeps large files on disk,
  but bytes in memory.
- **Changing `source` loads the new document** in the same `PDFView`, in a new viewer
  underneath: `onViewCreated` hands you a new controller. Sources compare by value, so
  rebuilding with an equal source keeps the document open.
- **Network caching is opt-in.** For offline files that survive an app restart, download the
  file yourself (for example with `package:http` and `path_provider`) and pass
  `PdfSource.file`.
- **Plain `http://` URLs are blocked by default** on Android 9+ and iOS. Use `https://`.
- **On the web, the server must allow your site to read the file** (CORS), including any
  custom `headers`.
- **`filePath` and `pdfData` still work**: they are the same as `PdfSource.file` and
  `PdfSource.bytes`. Give exactly one of `source`, `filePath` and `pdfData`.
- PDF is the only document format.
