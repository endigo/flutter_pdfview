/// Tells when a download will take long enough to show pages before it is done.
class SlowDownload {
  /// Calls [_onSlow] at most once, for a download of [_total] bytes that starts now.
  SlowDownload(this._total, this._onSlow);

  /// A smaller file is not worth more requests.
  static const int _minBytes = 512 << 10;
  static const Duration _patience = Duration(milliseconds: 500);

  final int _total;
  final void Function() _onSlow;
  final Stopwatch _time = Stopwatch()..start();
  bool _isDecided = false;

  /// Has to be called with the number of bytes that were [received] so far.
  void update(int received) {
    if (_isDecided || _total < _minBytes || received <= 0 || _time.elapsed < _patience) return;
    final Duration remaining = _time.elapsed * ((_total - received) / received);
    if (remaining <= _patience * 2) return;
    _isDecided = true;
    _onSlow();
  }
}

/// What tells two versions of a document with the same length apart, if anything does.
///
/// A weak [etag] alone does not: it can stay the same for other bytes.
String? versionOf({required String? etag, required String? lastModified}) {
  if (etag != null && _strongTag.hasMatch(etag)) return etag;
  if (lastModified == null || !_date.hasMatch(lastModified)) return null;
  return '$etag $lastModified';
}

final RegExp _strongTag = RegExp(r'^"[^"]*"$');
final RegExp _date = RegExp(r'^\w{3}, \d{2} \w{3} \d{4} \d{2}:\d{2}:\d{2} GMT$');
