import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'worker_pool.dart';

/// One budget across all documents. A release never occupies a drawing worker.
final class IdleRelease {
  /// The job returns false if the allocator does not support releasing pages.
  IdleRelease(this._job);

  final WorkerJob<bool> _job;
  final _worker = WorkerPool(1);
  static const _threshold = 8 << 20;
  static const _quiet = Duration(milliseconds: 280);
  static const _interval = Duration(milliseconds: 750);

  int _active = 0;
  int _freed = 0;
  Timer? _timer;
  final _sinceRelease = Stopwatch();
  WorkerTask<bool>? _task;
  bool _disabled = false;

  /// Includes queued draws, uploads and opens, even across different views.
  void begin() {
    _active++;
    _cancel();
  }

  /// Count only buffers we freed. Trim and close also drop unmeasured caches.
  void end({int bytes = 0, bool droppedCache = false}) {
    assert(_active > 0);
    _active--;
    _freed += droppedCache ? _threshold : bytes;
    _schedule();
  }

  /// Scrolling and zooming can draw entirely from cached images.
  void defer() {
    _cancel();
    _schedule();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _task?.cancel();
  }

  void _schedule() {
    if (_disabled || _active != 0 || _task != null || _freed < _threshold) return;
    final remaining = _sinceRelease.isRunning ? _interval - _sinceRelease.elapsed : Duration.zero;
    _timer = Timer(remaining > _quiet ? remaining : _quiet, _release);
  }

  Future<void> _release() async {
    _timer = null;
    _freed = 0;
    final task = _task = _worker.submit(_job);
    try {
      switch (await task.result) {
        case true:
          _sinceRelease
            ..reset()
            ..start();
        case false:
          _disabled = true;
        case null:
          // Cancelled while the worker was starting. Keep the outstanding request.
          _freed += _threshold;
      }
    } catch (_) {
      // A worker or libc lookup failure must not affect the document.
      _disabled = true;
    } finally {
      _task = null;
      _schedule();
    }
  }
}

/// Bionic's normal purge. The more aggressive M_PURGE_ALL can take much longer.
final class AndroidPurge extends WorkerJob<bool> {
  /// Runs only on Android.
  const AndroidPurge();

  static const _mPurge = -101;
  static final _mallopt = _lookup();

  @override
  bool run() => (_mallopt?.call(_mPurge, 0) ?? 0) != 0;

  static int Function(int, int)? _lookup() {
    if (!Platform.isAndroid) return null;
    final libc = DynamicLibrary.open('libc.so');
    if (!libc.providesSymbol('mallopt') || _sdk(libc) < 28) return null;
    return libc.lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>('mallopt');
  }

  // android_get_device_api_level itself is only exported from API 29.
  static int _sdk(DynamicLibrary libc) => using((arena) {
    final get = libc
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
          int Function(Pointer<Utf8>, Pointer<Utf8>)
        >('__system_property_get');
    final value = arena<Uint8>(92).cast<Utf8>(); // PROP_VALUE_MAX
    if (get('ro.build.version.sdk'.toNativeUtf8(allocator: arena), value) <= 0) return 0;
    return int.tryParse(value.toDartString()) ?? 0;
  });
}
