---
title: Downloads and caching
description: Show download progress, offer a retry, show pages while a document downloads, reuse downloads, and keep documents after an app restart.
---

`PdfSource.network` downloads the document in Dart, then opens it like a file. `PDFView`
reports the transfer and can draw its own loading and error states.

On Android and macOS the app must be allowed to use the network; see
[Platform setup](/start/installation/#platform-setup).

```dart
final cache = PdfDownloadCache(maxEntries: 4, duration: const Duration(minutes: 15));

PDFView(
  source: PdfSource.network(url, cache: cache),
  onDownloadProgress: (received, total) => debugPrint('$received of ${total ?? "?"} bytes'),
  loadingBuilder: (context, progress) =>
      Center(child: CircularProgressIndicator(value: progress)),
  errorBuilder: (context, error, retry) =>
      Center(child: TextButton(onPressed: retry, child: const Text('Retry'))),
)
```

## Progress

- `loadingBuilder` takes precedence over `placeholder`.
- Progress is between 0 and 1, or null when the total is unknown. On the web the total is also
  unknown when the browser cannot show whether a cross-origin response was compressed.
- A cache hit sends no download events.
- These builders cover the network transfer only. After the file opens, use `onRender`,
  `onError` and `onPasswordRequired` as usual.

## Errors and retry

On a download failure `onError` still fires, and `errorBuilder` gets a `retry` callback.
A retry starts a fresh request.

## Show pages while the document downloads

Since 2.10.0, a large document can show its first pages before all of it is there:

```dart
PDFView(source: PdfSource.network(url, progressive: true))
```

If the download turns out to be slow, the pages that the reader looks at are fetched first, with
requests of their own. The normal download goes on meanwhile and takes over when it is complete. In a
test with a 20 MB scan at 500 KB per second, the first page showed after about 3 seconds instead of 40.

It works where the [Rust engine](/platforms/web-desktop/) draws the pages: on the web and desktop, and on
phones with `flutter_pdfview_android_rust` or `flutter_pdfview_ios_rust`. The server has to support range
requests (status 206) and send an `ETag` or `Last-Modified` header, as most file servers and storage
services do. The header shows that all parts belong to the same version of the file. A browser hides it
for a server on another origin, unless that server lists it in `Access-Control-Expose-Headers`; a file
that is replaced during the download could then show a wrong page until the download is complete. In all other cases, and for
encrypted or damaged documents, the document opens once it is downloaded, as without the option.

- It is off by default because it sends more requests to your server, and downloads some parts twice.
- `loadingBuilder` shows until the first page is there. `onDownloadProgress` goes on until the end.
- Until the download is complete, a search and the outline wait for it, links inside the document do
  nothing, and form fields may look empty.
- If the download fails, the pages are taken away and `errorBuilder` shows, as usual.
- `PdfDocument` and `PdfPageThumbnail` always wait for the whole document.

## The session cache

Create a cache once, outside `build`, and share it between views for the same user. Leave out
`cache` to release each download when its viewer closes.

- It holds temporary files (blob URLs on the web) and evicts the least recently used document
  first.
- The key includes the URL and the explicit request headers.
- Responses with `no-store` or `no-cache` are not kept, and a shorter `max-age` limits how
  long they are. The cache does not revalidate files.

:::caution[One cache per account]
Use a separate cache per account and call `cache.clear()` on sign-out, especially when
authentication uses browser cookies. Clearing leaves open viewers readable.
:::

## Keep documents after an app restart

Since 2.8.0, `PdfDownloadCache.persistent` saves downloads on the device. They open again after a
restart, and without a connection:

```dart
PDFView(
  source: PdfSource.network(url, cache: PdfDownloadCache.persistent()),
)
```

It works for `PdfDocument` and `PdfPageThumbnail` too. You can create it anywhere, also in `build`:
caches with the same `name` share their documents.

| When you open a saved document | What happens |
|---|---|
| Less than `duration` has passed (7 days, or less if the server's `max-age` or `no-cache` says so) | It opens without a request |
| Later | The server is asked whether it changed. If the server supports that (`ETag` or `Last-Modified`), an unchanged document is not downloaded again |
| The server cannot be reached, or fails | The saved document opens |
| The server refuses, for example with 403 or 404 | `onError` reports it, and the document is not shown |

- It keeps the 50 documents that were used last. Change that with `maxEntries`.
- Documents sent with `no-store` are not saved. Those sent with `no-cache` or `must-revalidate` are,
  and they open without a connection too (not on the web). If a document must never open without the server's
  approval, send it with `no-store`, or open it without this cache.
- The files are in the app's cache folder, so the system may delete them when it needs space. For a
  document that must stay, download it yourself to the app's documents folder and pass
  `PdfSource.file`.
- On the web, documents are kept only while the page is open, as in the session cache. An expired one
  is downloaded again, so it does not open without a connection.

### Tokens and signed URLs

A document is found again by its URL and headers. If those change for the same document, give it a
`cacheKey`, and never use one key for two documents:

```dart
PdfSource.network(
  signedUrl,
  headers: {'Authorization': 'Bearer $token'},
  cache: PdfDownloadCache.persistent(name: userId),
  cacheKey: 'invoice-$invoiceId',
)
```

:::caution[One name per account]
Give each signed-in user a `name` of their own, and call
`await PdfDownloadCache.persistent(name: userId).clear()` on sign-out. Otherwise the next user of
the device could open the documents of the last one. The files are not encrypted.

`clear()` throws if it could not delete the file of a closed document; call it again to retry. The
file of a document that is still open or loading is deleted when that document closes, without an
error if that fails, so close it first.
:::

### Moving from flutter_cached_pdfview

[`flutter_cached_pdfview`](https://pub.dev/packages/flutter_cached_pdfview) 0.5.0 needs
`flutter_pdfview` 1.x, so an app cannot use it together with 2.x. Replace

```dart
PDF().cachedFromUrl(url, placeholder: ..., errorWidget: ...)
```

with

```dart
PDFView(
  source: PdfSource.network(Uri.parse(url), cache: PdfDownloadCache.persistent()),
  loadingBuilder: (context, progress) => ..., // from 0 to 1, or null
  errorBuilder: (context, error, retry) => ...,
)
```

Documents that it saved are downloaded once more.
