part of '../../flutter_pdfview.dart';

/// A bounded, opt-in cache of complete PDF downloads for this app session.
///
/// Reuse one instance across views. Entries use the URL and all explicit
/// headers as their key. Use separate instances for separate signed-in users,
/// including when the browser supplies cookies. Call [clear] on sign-out.
///
/// An open viewer keeps its file (on web, its blob URL) until it closes, even
/// if the cache is cleared or the entry expires.
final class PdfDownloadCache {
  /// Holds up to [maxEntries] downloads for at most [duration] each.
  PdfDownloadCache({this.maxEntries = 4, this.duration = const Duration(minutes: 15)}) {
    if (maxEntries <= 0) throw ArgumentError.value(maxEntries, 'maxEntries');
    if (duration <= Duration.zero) throw ArgumentError.value(duration, 'duration');
  }

  /// Maximum number of retained documents.
  final int maxEntries;

  /// Maximum age since a download completed.
  final Duration duration;

  final Map<NetworkPdfSource, _DownloadedPdf> _entries = <NetworkPdfSource, _DownloadedPdf>{};
  int _generation = 0;

  /// Evicts all documents and prevents pending requests from refilling the cache.
  void clear() {
    _generation++;
    for (final _DownloadedPdf pdf in _entries.values) {
      pdf._expire();
    }
    _entries.clear();
  }

  void _evict(NetworkPdfSource key) => _entries.remove(key)?._expire();

  void _store(NetworkPdfSource key, _DownloadedPdf pdf, Duration ttl) {
    _evict(key);
    if (_entries.length >= maxEntries) _evict(_entries.keys.first);
    _entries[key] = pdf.retain();
    pdf._expiresAt = DateTime.now().add(ttl);
    pdf._expiry = Timer(ttl, () => _evict(key));
  }
}

/// A temporary file with one reference per viewer and one while cached.
final class _DownloadedPdf {
  /// Takes ownership of [path].
  _DownloadedPdf(this.path);

  /// The local file or browser blob URL.
  final String path;
  int _references = 1;
  Timer? _expiry;
  late DateTime _expiresAt;

  void _expire() {
    _expiry?.cancel();
    release();
  }

  /// Acquires a reference for another owner.
  _DownloadedPdf retain() {
    _references++;
    return this;
  }

  /// Deletes the temporary file when its last owner is done with it.
  void release() {
    if (--_references == 0) unawaited(deleteDownloadedFile(path));
  }
}

/// How long a response with [cacheControl] may stay cached, at most [limit].
///
/// Null when it must not be cached: `no-store`, `no-cache`, or a `max-age`
/// that is zero, negative or not a number.
Duration? _cacheLifetime(Duration? limit, String? cacheControl) {
  Duration? ttl = limit;
  for (final String directive in (cacheControl ?? '').toLowerCase().split(',')) {
    final List<String> parts = directive.trim().split('=');
    switch (parts.first.trim()) {
      case 'no-store':
      case 'no-cache':
        ttl = null;
      case 'max-age':
        final int? seconds = parts.length == 2
            ? int.tryParse(parts.last.replaceAll('"', '').trim())
            : null;
        if (seconds == null || seconds <= 0) {
          ttl = null;
        } else if (ttl != null && Duration(seconds: seconds) < ttl) {
          // Whole durations: a 1500 ms limit under max-age=1 keeps 1 s, not 1500 ms.
          ttl = Duration(seconds: seconds);
        }
    }
  }
  return ttl;
}

/// Reuses a completed download or starts a cancellable request.
Future<_DownloadedPdf> _loadPdf({
  required Uri url,
  required Map<String, String>? headers,
  required PdfDownloadCache? cache,
  required void Function(PdfDownload) onStart,
  required bool Function() isCurrent,
  required void Function(int, int?)? onProgress,
}) async {
  final NetworkPdfSource id = NetworkPdfSource(
    url,
    headers: headers == null ? null : Map<String, String>.unmodifiable(headers),
  );
  final int? generation = cache?._generation;
  final _DownloadedPdf? hit = cache?._entries[id];
  if (cache != null && hit != null) {
    final bool exists = await downloadedFileExists(hit.path);
    if (!isCurrent()) throw StateError('Download cancelled');
    if (identical(cache._entries[id], hit)) {
      if (exists && DateTime.now().isBefore(hit._expiresAt)) {
        cache._entries.remove(id);
        cache._entries[id] = hit;
        return hit.retain();
      }
      cache._evict(id);
    }
  }

  Duration? ttl = cache?.duration;
  final PdfDownload download = startDownloadToTemporaryFile(
    url,
    headers: id.headers,
    onProgress: onProgress,
    onCacheControl: (String? value) => ttl = _cacheLifetime(ttl, value),
  );
  onStart(download);
  final _DownloadedPdf pdf = _DownloadedPdf(await download.path);
  if (cache != null && generation == cache._generation && isCurrent() && ttl != null) {
    cache._store(id, pdf, ttl!);
  }
  return pdf;
}
