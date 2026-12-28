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
  /// Documents sent with `no-store` are not saved. Those sent with `no-cache` or
  /// `must-revalidate` are checked every time, or when they expire, but still open
  /// without a connection.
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
  /// Completes when the files are deleted, apart from those of open documents and
  /// of documents that are still loading: they go when the document closes. A
  /// [PdfDownloadCache.persistent] cache throws if it could not delete everything.
  /// Those files are not used again, and calling this again retries.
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
  Object? _openError;
  Future<void> _saving = Future<void>.value();

  /// How many downloads were started since the app started.
  int requests = 0;

  /// Which of [requests] last decided what is kept of each document.
  final Map<String, int> decisions = <String, int>{};

  /// How often the server refused each document since the app started.
  final Map<String, int> refusals = <String, int>{};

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
      final Map<String, _DownloadedPdf> restored = <String, _DownloadedPdf>{};
      if (await opened.readIndex() case final List<Object?> index) {
        for (final Object? entry in index) {
          if (entry case {
            'key': final String key,
            'file': final String file,
            'expires': final int expires,
            'lifetime': final int lifetime,
          }) {
            restored[key] = _DownloadedPdf('${opened.path}/$file')
              ..expiresAt = DateTime.fromMillisecondsSinceEpoch(expires)
              ..lifetime = Duration(milliseconds: lifetime)
              ..resource = entry['resource'] as String?
              ..servedBy = entry['servedBy'] as String?
              ..etag = entry['etag'] as String?
              ..lastModified = entry['lastModified'] as String?;
          }
        }
      }
      _DownloadedPdf._undeleted.addAll(
        await opened.keepOnly(<String>{
          for (final _DownloadedPdf pdf in restored.values) pdf.fileName,
        }),
      );
      for (final MapEntry<String, _DownloadedPdf>(:String key, value: _DownloadedPdf pdf)
          in restored.entries) {
        unawaited(evict(key));
        entries[key] = pdf;
      }
      folder = opened;
    } catch (error) {
      _openError = error;
      debugPrint('flutter_pdfview: downloads are not kept after this run: $error');
    }
  }

  Future<void> clear() async {
    generation++;
    if (_name == null) {
      await Future.wait(<Future<void>>[for (final String key in entries.keys.toList()) evict(key)]);
      return;
    }
    await open();
    if (_openError != null) {
      _openError = null;
      _opening = null;
    }
    // Another call can be opening it again already.
    await open();
    final List<_DownloadedPdf> removed = entries.values.toList();
    entries.clear();
    if (_openError case final Object error) {
      for (final _DownloadedPdf pdf in removed) {
        unawaited(pdf._expire());
      }
      throw error;
    }
    try {
      // First the list: a file that it does not mention is never opened again.
      await _writeIndex();
    } finally {
      await Future.wait(<Future<void>>[for (final _DownloadedPdf pdf in removed) pdf._expire()]);
      for (final String path in _DownloadedPdf._undeleted.toList()) {
        if (!path.startsWith('${folder!.path}/')) continue;
        await deleteFile(path);
        _DownloadedPdf._undeleted.remove(path);
      }
    }
  }

  Future<void> evict(String key) => entries.remove(key)?._expire() ?? Future<void>.value();

  void put(String key, _DownloadedPdf pdf, Duration lifetime, PdfDownloadCache limits) {
    final bool saved = folder != null;
    final bool memoryOnly = _name != null && !saved;
    final int capacity = memoryOnly ? math.min(limits.maxEntries, 4) : limits.maxEntries;
    unawaited(evict(key));
    entries[key] = pdf.retain();
    _trim(capacity);
    pdf.renew(lifetime);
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
  void touch(String key, PdfDownloadCache limits) {
    entries[key] = entries.remove(key)!;
    _trim(limits.maxEntries);
    unawaited(_save());
  }

  void _trim(int capacity) {
    while (entries.length > capacity) {
      unawaited(evict(entries.keys.first));
    }
  }

  /// Forgets the document of [key], also in the next run of the app.
  Future<void> forget(String key) {
    unawaited(evict(key));
    return _save();
  }

  /// Keeps running requests from saving or showing what they know about [key].
  void refuse(String key) => refusals.update(key, (int count) => count + 1, ifAbsent: () => 1);

  Future<void> _save() async {
    try {
      await _writeIndex();
    } catch (error) {
      debugPrint('flutter_pdfview: could not save the list of downloads: $error');
    }
  }

  Future<void> _writeIndex() {
    final Future<void> written = _saving.then(
      (_) => folder?.writeIndex(<Object>[
        for (final MapEntry<String, _DownloadedPdf>(:String key, value: _DownloadedPdf pdf)
            in entries.entries)
          <String, Object?>{
            'key': key,
            'file': pdf.fileName,
            'expires': pdf.expiresAt.millisecondsSinceEpoch,
            'lifetime': pdf.lifetime.inMilliseconds,
            'resource': pdf.resource,
            'servedBy': pdf.servedBy,
            'etag': pdf.etag,
            'lastModified': pdf.lastModified,
          },
      ]),
    );
    _saving = written.catchError((Object _) {});
    return written;
  }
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

  /// How long the last answer of the server made this fresh.
  late Duration lifetime;

  /// Which resource this was requested as, see [_resourceOf].
  String? resource;

  /// Which resource answered, after redirects. [etag] and [lastModified] are its own.
  String? servedBy;

  /// What the server calls this version of the document.
  String? etag;
  String? lastModified;

  String get fileName => path.substring(path.lastIndexOf('/') + 1);

  /// Files whose deletion has not succeeded yet. [_PdfStore.clear] tries again.
  static final Set<String> _undeleted = <String>{};

  /// Makes this fresh for [lifetime] from now.
  void renew(Duration lifetime) {
    this.lifetime = lifetime;
    expiresAt = DateTime.now().add(lifetime);
  }

  /// Whether this still opens without a request in a cache that allows [duration].
  bool isFreshFor(Duration duration) {
    final Duration excess = lifetime > duration ? lifetime - duration : Duration.zero;
    return DateTime.now().isBefore(expiresAt.subtract(excess));
  }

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
  Future<void> release() async {
    if (--_references > 0) return;
    _undeleted.add(path);
    try {
      await deleteFile(path);
      _undeleted.remove(path);
    } catch (_) {
      // Stays in the list.
    }
  }
}

String _digest(Object value) => sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// Identifies the document of [source]. Hashed, because it is saved on the device
/// and headers and URLs can hold secrets.
String _cacheKeyOf(NetworkPdfSource source) {
  final String? key = source.cacheKey;
  if (key != null) return _digest(<String>['key', key]);
  final Map<String, String> headers = <String, String>{
    for (final MapEntry<String, String>(:String key, :String value)
        in (source.headers ?? const <String, String>{}).entries)
      key.toLowerCase(): value,
  };
  return _digest(<String>[
    'url',
    '${source.url}',
    for (final String name in headers.keys.toList()..sort()) ...<String>[name, headers[name]!],
  ]);
}

/// The address without the query, which is where signed URLs differ.
///
/// An `ETag` only means something for the resource it came from, and a `cacheKey`
/// can outlive a move to another one.
String _resourceOf(Uri url) => _digest(<String>[url.replace(query: '', fragment: '').toString()]);

/// How long a response with [cacheControl] stays fresh, at most [limit]. It was
/// already kept for [age] seconds on the way, for example by a CDN.
///
/// Null when it must not be kept (`no-store`), and zero when it must be checked
/// each time: `no-cache`, or a `max-age` that is zero, negative or not a number.
Duration? _cacheLifetime(Duration limit, String? cacheControl, String? age) {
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
        final Duration maxAge = Duration(
          seconds: math.max(0, seconds - math.max(0, int.tryParse(age ?? '') ?? 0)),
        );
        if (maxAge < lifetime) lifetime = maxAge;
    }
  }
  return lifetime;
}

/// Reuses a completed download or starts a cancellable request.
///
/// [onPartial] gets a slow download that nothing saved can take the place of.
Future<_DownloadedPdf> _loadPdf(
  NetworkPdfSource source, {
  required void Function(PdfDownload) onStart,
  required bool Function() isCurrent,
  required void Function(int, int?)? onProgress,
  void Function(PdfPartialFile file)? onPartial,
}) async {
  final PdfDownloadCache? cache = source.cache;
  final Map<String, String> headers = <String, String>{...?source.headers};
  if (cache == null) {
    final PdfDownload download = startDownloadToTemporaryFile(
      source.url,
      headers: headers,
      onProgress: onProgress,
      onPartial: onPartial,
    );
    onStart(download);
    final String? path = await download.path;
    if (path == null) throw StateError('HTTP 304 while downloading the PDF');
    return _DownloadedPdf(path);
  }

  // The cache has its own conditions, and keeps only whole documents.
  const Set<String> ignored = <String>{'if-none-match', 'if-modified-since', 'range'};
  headers.removeWhere((String name, _) => ignored.contains(name.toLowerCase()));

  final _PdfStore store = cache._store;
  final String key = _cacheKeyOf(source);
  final int generation = store.generation;
  bool isCleared() => generation != store.generation;
  final int? refusals = store.refusals[key];
  bool isRefused() => refusals != store.refusals[key];
  if (store._name != null) {
    await store.open();
    if (!isCurrent()) throw StateError('Download cancelled');
  }

  _DownloadedPdf? saved = isCleared() ? null : store.entries[key]?.retain();
  if (saved != null) {
    final bool exists = await downloadedFileExists(saved.path);
    if (!isCurrent()) {
      unawaited(saved.release());
      throw StateError('Download cancelled');
    }
    final bool kept = identical(store.entries[key], saved);
    if (kept && exists && saved.isFreshFor(cache.duration)) {
      store.touch(key, cache);
      return saved;
    }
    if (!kept || !exists || store.folder == null) {
      if (kept) unawaited(store.evict(key));
      unawaited(saved.release());
      saved = null;
    }
  }

  final int request = ++store.requests;
  bool isNewest() => request > (store.decisions[key] ?? 0);
  final String resource = _resourceOf(source.url);
  final bool isSameResource = saved?.resource == resource;
  final bool asksForChanges = isSameResource && (saved?.etag ?? saved?.lastModified) != null;
  bool isRetry = false;
  try {
    String? cacheControl;
    String? age;
    String? servedBy;
    String? etag;
    String? lastModified;
    final PdfDownload download = startDownloadToTemporaryFile(
      source.url,
      headers: <String, String>{
        ...headers,
        if (isSameResource) ...<String, String>{
          'If-None-Match': ?saved?.etag,
          'If-Modified-Since': ?saved?.lastModified,
        },
      },
      onProgress: onProgress,
      onHeaders: (Uri url, String? Function(String name) header) {
        servedBy = _resourceOf(url);
        cacheControl = header('cache-control');
        age = header('age');
        etag = header('etag');
        lastModified = header('last-modified');
      },
      onPartial: saved == null ? onPartial : null,
      directory: store.folder?.path,
      connectionTimeout: Duration(seconds: saved == null ? 30 : 5),
      // A server that stops answering must not keep the saved document away.
      idleTimeout: saved == null ? null : const Duration(seconds: 10),
    );
    onStart(download);
    final String? path = await download.path;
    final Duration? lifetime = _cacheLifetime(cache.duration, cacheControl, age);
    if (path == null) {
      if (saved == null) throw StateError('HTTP 304 while downloading the PDF');
      final bool kept = identical(store.entries[key], saved);
      final bool isOther = asksForChanges && servedBy != saved.servedBy;
      if (isOther) {
        // "Unchanged" is about the document that the address redirects to now.
        saved
          ..etag = null
          ..lastModified = null;
      }
      if (isOther || (!kept && (isRefused() || !isCleared()))) {
        // Or another request replaced the document meanwhile, or learned that it is refused.
        unawaited(saved.release());
        saved = null;
        if (isCleared()) throw StateError('The saved document can no longer be used');
        isRetry = true;
        return await _loadPdf(
          source,
          onStart: onStart,
          isCurrent: isCurrent,
          onProgress: onProgress,
          onPartial: onPartial,
        );
      }
      if (kept && isNewest()) {
        store.decisions[key] = request;
        if (lifetime == null) {
          await store.forget(key);
          if (isRefused()) throw StateError('The document was refused');
        } else {
          // Without a new policy, the one that came with the document still holds.
          saved.renew(
            cacheControl == null && saved.lifetime < lifetime ? saved.lifetime : lifetime,
          );
          store.touch(key, cache);
        }
      }
      return saved;
    }

    final _DownloadedPdf pdf = _DownloadedPdf(path)
      ..resource = resource
      ..servedBy = servedBy
      ..etag = etag
      ..lastModified = lastModified;
    final bool isPdf = store.folder == null || await isPdfFile(path);
    if (saved != null) {
      unawaited(saved.release());
      saved = null;
      final _DownloadedPdf? current = store.entries[key];
      if (!isPdf && current != null && isCurrent() && !isCleared()) {
        unawaited(pdf.release());
        store.touch(key, cache);
        return current.retain();
      }
    }
    if (isCleared() || !isCurrent() || !isPdf || isRefused() || !isNewest()) return pdf;
    store.decisions[key] = request;
    if (lifetime != null && (lifetime > Duration.zero || store.folder != null)) {
      store.put(key, pdf, lifetime, cache);
    } else {
      await store.forget(key);
    }
    return pdf;
  } catch (error) {
    if (isRetry) rethrow;
    final int? status = httpStatusOf(error);
    if (status == 403 || status == 404 || status == 410) {
      store.refuse(key);
      // After clear(), the document can belong to a new sign-in.
      if (!isCleared()) await store.forget(key);
    }
    if (saved == null) rethrow;
    final bool isFinal = status != null && status < 500 && status != 408 && status != 429;
    unawaited(saved.release());
    // As above: only what the cache holds now may still be shown.
    final _DownloadedPdf? current = store.entries[key];
    if (current == null || isFinal || !isCurrent() || isCleared()) rethrow;
    store.touch(key, cache);
    return current.retain();
  }
}
