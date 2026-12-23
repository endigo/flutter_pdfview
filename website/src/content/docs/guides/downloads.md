---
title: Downloads and caching
description: Show download progress, offer a retry, reuse downloads, and keep documents after an app restart.
---

`PdfSource.network` downloads the document in Dart, then opens it like a file. `PDFView`
reports the transfer and can draw its own loading and error states.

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

The session cache ends with the app. To open a document again later, or offline, keep the file with
[`flutter_cache_manager`](https://pub.dev/packages/flutter_cache_manager) and open it with
`PdfSource.file`. This works everywhere except on the web:

```dart
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Downloads [url] once. If the server cannot be reached, opens an expired copy.
Future<PdfSource> savedPdf(String url) async {
  final cache = DefaultCacheManager();
  try {
    return PdfSource.file((await cache.getSingleFile(url)).path);
  } on HttpExceptionWithStatus {
    rethrow; // The server refused, so do not show the saved copy.
  } catch (_) {
    final saved = await cache.getFileFromCache(url);
    if (saved == null) rethrow;
    return PdfSource.file(saved.file.path);
  }
}
```

Call it once, for example in `initState`, and show the result with a `FutureBuilder`.

- A saved file opens without a download until it expires: after the `max-age` that the server sends,
  at once with `no-cache`, and otherwise after 7 days. Then it is downloaded again.
- `no-store` and `max-age=0` have no effect in `flutter_cache_manager` 3.6.0. Do not save documents
  this way that must not stay on the device, or that must always be up to date.
- By default files are removed when they have not been used for 30 days, or when there are more
  than 200. They are in the app's temporary folder, so the system can remove them sooner. For
  documents that must stay, save them in the app's documents folder instead.
- Files are stored by URL. If the same URL gives each user a different document, use a key made
  of the user and the URL, such as `'$userId $url'`: `getSingleFile(url, key: key)` and
  `getFileFromCache(key)`. Call `emptyCache()` on sign-out.

### Moving from flutter_cached_pdfview

[`flutter_cached_pdfview`](https://pub.dev/packages/flutter_cached_pdfview) 0.5.0 needs
`flutter_pdfview` 1.x, so an app cannot use it together with 2.x. It saves files with
`flutter_cache_manager` too, so the function above replaces `PDF().cachedFromUrl(url)`.
