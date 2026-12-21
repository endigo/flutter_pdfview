---
title: Downloads and caching
description: Show download progress, offer a retry, and keep documents in a session cache.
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

For documents that must survive an app restart, download them yourself and pass
`PdfSource.file`.
