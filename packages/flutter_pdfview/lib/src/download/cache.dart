part of '../../flutter_pdfview.dart';

/// Keeps complete PDF downloads, so that they open again without a new one.
///
/// `PdfDownloadCache()` keeps a few documents while the app runs.
/// [PdfDownloadCache.persistent] keeps them on the device, so that they also
/// open after a restart and without a connection.
///
/// A document is found again by its URL and all explicit headers, or by the
/// `cacheKey` of its [PdfSource.network]. Use a separate cache for each signed-in
/// user, including when the browser supplies cookies. Call [clear] on sign-out.
///
/// An open viewer keeps its file (on web, its blob URL) until it closes, even
/// if the cache is cleared or the entry expires.
final class PdfDownloadCache {
  /// Holds up to [maxEntries] downloads for at most [duration] each, while the
  /// app runs. Create it once and share it between views.
  PdfDownloadCache({this.maxEntries = 4, this.duration = const Duration(minutes: 15)})
    : _store = _PdfStore(null) {
    _checkLimits();
  }

  /// Keeps up to [maxEntries] downloads on the device, in the app's cache folder.
  ///
  /// A saved document opens without a request for [duration], or for less if the
  /// server says so. After that the server is asked whether it changed, and the
  /// saved document is used if it did not, or if the server cannot be reached.
  /// It is not shown when the server refuses the request, for example with 403.
  /// Documents sent with `no-store` are not saved.
  ///
  /// Caches with the same [name] share their documents, so it does not matter
  /// where you create one. Give each signed-in user a [name] of their own.
  ///
  /// The system may delete the files when it needs space. The web has no such
  /// folder: there, this keeps documents like `PdfDownloadCache()`.
  PdfDownloadCache.persistent({
    String name = 'default',
    this.maxEntries = 50,
    this.duration = const Duration(days: 7),
  }) : _store = _PdfStore.named(name) {
    _checkLimits();
  }

  void _checkLimits() {
    if (maxEntries <= 0) throw ArgumentError.value(maxEntries, 'maxEntries');
    if (duration <= Duration.zero) throw ArgumentError.value(duration, 'duration');
  }

  /// Maximum number of retained documents. The least recently used goes first.
  final int maxEntries;

  /// How long a document opens without asking the server again.
  final Duration duration;

  final _PdfStore _store;

  /// Removes all documents and prevents pending requests from refilling the cache.
  ///
  /// Completes when the files are deleted, apart from those that are still open.
  Future<void> clear() => _store.clear();

  @override
  bool operator ==(Object other) =>
      other is PdfDownloadCache &&
      other._store == _store &&
      other.maxEntries == maxEntries &&
      other.duration == duration;

  @override
  int get hashCode => Object.hash(_store, maxEntries, duration);
}

/// The documents of a [PdfDownloadCache], the least recently used first.
final class _PdfStore {
  _PdfStore(this._name);

  factory _PdfStore.named(String name) => _named.putIfAbsent(name, () => _PdfStore(name));

  static final Map<String, _PdfStore> _named = <String, _PdfStore>{};

  /// Null for a cache that ends with the app.
  final String? _name;

  final Map<String, _DownloadedPdf> entries = <String, _DownloadedPdf>{};
  int generation = 0;
  Future<void>? _opening;
  Future<void> _saving = Future<void>.value();

  /// Null while documents are only kept as long as the app runs.
  PdfFolder? folder;

  /// Reads which documents earlier runs of the app saved.
  Future<void> open() => _opening ??= _open();

  Future<void> _open() async {
    final String? name = _name;
    if (name == null) return;
    try {
      final PdfFolder? opened = await PdfFolder.open(_digest(name));
      if (opened == null) return;
      if (await opened.readIndex() case final List<Object?> index) {
        for (final Object? entry in index) {
          if (entry case {
            'key': final String key,
            'file': final String file,
            'expires': final int expires,
          }) {
            entries[key] = _DownloadedPdf('${opened.path}/$file')
              ..expiresAt = DateTime.fromMillisecondsSinceEpoch(expires)
              ..etag = entry['etag'] as String?
              ..lastModified = entry['lastModified'] as String?;
          }
        }
      }
      await opened.keepOnly(<String>{
        for (final _DownloadedPdf pdf in entries.values) pdf.fileName,
      });
      folder = opened;
    } catch (error) {
      debugPrint('flutter_pdfview: downloads are not kept after this run: $error');
    }
  }

  Future<void> clear() async {
    generation++;
    final List<Future<void>> deletions = <Future<void>>[..._evictAll()];
    if (_name != null) {
      await open();
      deletions.addAll(_evictAll());
      await _save();
    }
    await Future.wait(deletions);
  }

  List<Future<void>> _evictAll() => <Future<void>>[
    for (final String key in entries.keys.toList()) evict(key),
  ];

  Future<void> evict(String key) => entries.remove(key)?._expire() ?? Future<void>.value();

  void put(String key, _DownloadedPdf pdf, Duration lifetime, PdfDownloadCache limits) {
    final bool saved = folder != null;
    final bool memoryOnly = _name != null && !saved;
    final int capacity = memoryOnly ? math.min(limits.maxEntries, 4) : limits.maxEntries;
    unawaited(evict(key));
    while (entries.length >= capacity) {
      unawaited(evict(entries.keys.first));
    }
    entries[key] = pdf.retain();
    pdf.expiresAt = DateTime.now().add(lifetime);
    if (saved) {
      unawaited(_save());
    } else {
      final Duration kept = memoryOnly && lifetime > const Duration(minutes: 15)
          ? const Duration(minutes: 15)
          : lifetime;
      pdf._expiry = Timer(kept, () => evict(key));
    }
  }

  /// Makes the document of [key] the most recently used one.
  void touch(String key) {
    entries[key] = entries.remove(key)!;
    unawaited(_save());
  }

  Future<void> _save() => _saving = _saving.then((_) async {
    try {
      await folder?.writeIndex(<Object>[
        for (final MapEntry<String, _DownloadedPdf>(:String key, value: _DownloadedPdf pdf)
            in entries.entries)
          <String, Object?>{
            'key': key,
            'file': pdf.fileName,
            'expires': pdf.expiresAt.millisecondsSinceEpoch,
            'etag': pdf.etag,
            'lastModified': pdf.lastModified,
          },
      ]);
    } catch (error) {
      debugPrint('flutter_pdfview: could not save the list of downloads: $error');
    }
  });
}

/// A downloaded file with one reference per viewer and one while cached.
final class _DownloadedPdf {
  /// Takes ownership of [path].
  _DownloadedPdf(this.path);

  /// The local file or browser blob URL.
  final String path;
  int _references = 1;
  Timer? _expiry;
  late DateTime expiresAt;

  /// What the server calls this version of the document.
  String? etag;
  String? lastModified;

  String get fileName => path.substring(path.lastIndexOf('/') + 1);

  Future<void> _expire() {
    _expiry?.cancel();
    return release();
  }

  /// Acquires a reference for another owner.
  _DownloadedPdf retain() {
    _references++;
    return this;
  }

  /// Deletes the file when its last owner is done with it.
  Future<void> release() => --_references == 0 ? deleteDownloadedFile(path) : Future<void>.value();
}

String _digest(Object value) => sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// Identifies the document of [source]. Hashed, because it is saved on the device
/// and headers and URLs can hold secrets.
String _cacheKeyOf(NetworkPdfSource source) {
  final String? key = source.cacheKey;
  if (key != null) return _digest(<String>[key]);
  final Map<String, String> headers = <String, String>{
    for (final MapEntry<String, String>(:String key, :String value)
        in (source.headers ?? const <String, String>{}).entries)
      key.toLowerCase(): value,
  };
  return _digest(<String>[
    '${source.url}',
    for (final String name in headers.keys.toList()..sort()) ...<String>[name, headers[name]!],
  ]);
}

/// How long a response with [cacheControl] stays fresh, at most [limit].
///
/// Null when it must not be kept (`no-store`), and zero when it must be checked
/// each time: `no-cache`, or a `max-age` that is zero, negative or not a number.
Duration? _cacheLifetime(Duration limit, String? cacheControl) {
  Duration lifetime = limit;
  for (final String directive in (cacheControl ?? '').toLowerCase().split(',')) {
    final List<String> parts = directive.trim().split('=');
    switch (parts.first.trim()) {
      case 'no-store':
        return null;
      case 'no-cache':
        lifetime = Duration.zero;
      case 'max-age':
        final int seconds =
            (parts.length == 2 ? int.tryParse(parts.last.replaceAll('"', '').trim()) : null) ?? 0;
        // Whole durations: a 1500 ms limit under max-age=1 keeps 1 s, not 1500 ms.
        final Duration maxAge = Duration(seconds: math.max(0, seconds));
        if (maxAge < lifetime) lifetime = maxAge;
    }
  }
  return lifetime;
}

/// Reuses a completed download or starts a cancellable request.
Future<_DownloadedPdf> _loadPdf(
  NetworkPdfSource source, {
  required void Function(PdfDownload) onStart,
  required bool Function() isCurrent,
  required void Function(int, int?)? onProgress,
}) async {
  final PdfDownloadCache? cache = source.cache;
  final Map<String, String> headers = <String, String>{...?source.headers};
  if (cache == null) {
    final PdfDownload download = startDownloadToTemporaryFile(
      source.url,
      headers: headers,
      onProgress: onProgress,
    );
    onStart(download);
    return _DownloadedPdf((await download.path)!);
  }

  final _PdfStore store = cache._store;
  final String key = _cacheKeyOf(source);
  final int generation = store.generation;
  bool isCleared() => generation != store.generation;
  if (store._name != null) await store.open();

  _DownloadedPdf? saved = isCleared() ? null : store.entries[key]?.retain();
  if (saved != null) {
    final bool exists = await downloadedFileExists(saved.path);
    if (!isCurrent()) {
      unawaited(saved.release());
      throw StateError('Download cancelled');
    }
    final bool kept = identical(store.entries[key], saved);
    if (kept && exists && DateTime.now().isBefore(saved.expiresAt)) {
      store.touch(key);
      return saved;
    }
    if (!kept || !exists || store.folder == null) {
      if (kept) unawaited(store.evict(key));
      unawaited(saved.release());
      saved = null;
    }
  }

  try {
    Duration? lifetime = cache.duration;
    String? etag;
    String? lastModified;
    final PdfDownload download = startDownloadToTemporaryFile(
      source.url,
      headers: <String, String>{
        ...headers,
        'If-None-Match': ?saved?.etag,
        'If-Modified-Since': ?saved?.lastModified,
      },
      onProgress: onProgress,
      onHeaders: (String? Function(String name) header) {
        lifetime = _cacheLifetime(cache.duration, header('cache-control'));
        etag = header('etag');
        lastModified = header('last-modified');
      },
      directory: store.folder?.path,
      connectionTimeout: Duration(seconds: saved == null ? 30 : 5),
    );
    onStart(download);
    final String? path = await download.path;
    if (path == null) {
      saved!.expiresAt = DateTime.now().add(lifetime ?? Duration.zero);
      if (identical(store.entries[key], saved)) store.touch(key);
      return saved;
    }

    final _DownloadedPdf pdf = _DownloadedPdf(path)
      ..etag = etag
      ..lastModified = lastModified;
    final bool isPdf = store.folder == null || await isPdfFile(path);
    if (saved != null) {
      if (!isPdf) {
        unawaited(pdf.release());
        return saved;
      }
      unawaited(saved.release());
      saved = null;
    }
    if (isCleared() || !isCurrent() || !isPdf) return pdf;
    if (lifetime case final Duration fresh when fresh > Duration.zero || store.folder != null) {
      store.put(key, pdf, fresh, cache);
    } else {
      unawaited(store.evict(key));
    }
    return pdf;
  } catch (error) {
    if (saved == null) rethrow;
    final int? status = httpStatusOf(error);
    final bool isRefused = status != null && status < 500 && status != 408 && status != 429;
    if (!isRefused && isCurrent() && !isCleared()) return saved;
    if ((status == 403 || status == 404 || status == 410) && identical(store.entries[key], saved)) {
      unawaited(store.evict(key));
      unawaited(store._save());
    }
    unawaited(saved.release());
    rethrow;
  }
}
