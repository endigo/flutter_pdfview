import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

/// Work a [WorkerPool] runs on another isolate.
///
/// Instances are copied to the worker, so they hold plain data only.
abstract class WorkerJob<T> {
  /// Const constructor for subclasses.
  const WorkerJob();

  /// Whether the pool should wait for this worker to start before dispatching
  /// the next job. The jobs still run concurrently.
  bool get orderedStart => false;

  /// Runs on the worker isolate. A thrown error reaches the caller.
  T run();
}

/// A job handed to [WorkerPool.submit].
final class WorkerTask<T> {
  WorkerTask._(this._job, this._urgent);

  final WorkerJob<T> _job;
  final bool _urgent;
  final Completer<T?> _completer = Completer<T?>();
  bool _started = false;

  /// The result, or null when the task was cancelled before it started.
  Future<T?> get result => _completer.future;

  /// Drops the task if it has not started. Returns whether it did.
  bool cancel() {
    if (_started || _completer.isCompleted) {
      return false;
    }
    _completer.complete(null);
    return true;
  }
}

/// Long-lived isolates that run blocking engine calls.
///
/// Jobs wait on the calling isolate and are sent one per idle worker, so a
/// queued job can still be cancelled. Urgent jobs overtake the others, which
/// keeps drawing responsive while a search reads every page.
final class WorkerPool {
  /// Creates a pool; isolates start when the first job arrives.
  WorkerPool(this.size) : assert(size > 0);

  /// The most isolates the pool starts.
  final int size;

  final Queue<WorkerTask<Object?>> _urgent = Queue<WorkerTask<Object?>>();
  final Queue<WorkerTask<Object?>> _normal = Queue<WorkerTask<Object?>>();
  final List<_Worker> _idle = <_Worker>[];
  int _workers = 0;
  ReceivePort? _starting;

  /// Queues [job].
  WorkerTask<T> submit<T>(WorkerJob<T> job, {bool urgent = false}) {
    final WorkerTask<T> task = WorkerTask<T>._(job, urgent);
    (task._urgent ? _urgent : _normal).add(task);
    _pump();
    return task;
  }

  WorkerTask<Object?>? _next() {
    for (final Queue<WorkerTask<Object?>> queue in <Queue<WorkerTask<Object?>>>[_urgent, _normal]) {
      while (queue.isNotEmpty) {
        final WorkerTask<Object?> task = queue.removeFirst();
        if (!task._completer.isCompleted) {
          return task;
        }
      }
    }
    return null;
  }

  void _pump() {
    while (_idle.isNotEmpty && _starting == null) {
      final WorkerTask<Object?>? task = _next();
      if (task == null) {
        return;
      }
      _run(_idle.removeLast(), task);
    }
    final int waiting = _urgent.length + _normal.length;
    if (waiting > 0 && _idle.isEmpty && _workers < size) {
      _workers++;
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    try {
      _idle.add(await _Worker.spawn());
    } catch (error, stack) {
      _workers--;
      if (_workers == 0) {
        // Nothing is left to run the queue.
        for (WorkerTask<Object?>? task = _next(); task != null; task = _next()) {
          task._completer.completeError(error, stack);
        }
      }
      return;
    }
    _pump();
  }

  Future<void> _run(_Worker worker, WorkerTask<Object?> task) async {
    task._started = true;
    final ReceivePort? started = task._job.orderedStart ? ReceivePort() : null;
    if (started != null) {
      _starting = started;
      started.listen((_) {
        started.close();
        _starting = null;
        _pump();
      });
    }
    try {
      task._completer.complete(await worker.run(task._job, started?.sendPort));
    } catch (error, stack) {
      task._completer.completeError(error, stack);
    }
    if (started != null && _starting == started) {
      started.close();
      _starting = null;
    }
    _idle.add(worker);
    _pump();
  }
}

final class _Worker {
  _Worker._(this._commands);

  final SendPort _commands;

  static Future<_Worker> spawn() async {
    final ReceivePort ready = ReceivePort();
    await Isolate.spawn(_main, ready.sendPort, debugName: 'flutter_pdfview engine');
    return _Worker._(await ready.first as SendPort);
  }

  Future<Object?> run(WorkerJob<Object?> job, SendPort? started) async {
    final ReceivePort reply = ReceivePort();
    _commands.send((job, reply.sendPort, started));
    final (Object? value, Object? error, String? stack) =
        await reply.first as (Object?, Object?, String?);
    if (error != null) {
      Error.throwWithStackTrace(error, StackTrace.fromString(stack ?? ''));
    }
    return value;
  }

  static void _main(SendPort ready) {
    final ReceivePort commands = ReceivePort();
    ready.send(commands.sendPort);
    commands.listen((Object? message) {
      final (WorkerJob<Object?> job, SendPort reply, SendPort? started) =
          message! as (WorkerJob<Object?>, SendPort, SendPort?);
      started?.send(null);
      try {
        reply.send((job.run(), null, null));
      } catch (error, stack) {
        reply.send((null, error, stack.toString()));
      }
    });
  }
}
