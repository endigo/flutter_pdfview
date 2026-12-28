import 'dart:async';
import 'dart:isolate';

import '../work_queue.dart';

/// Work a [WorkerPool] runs on another isolate.
///
/// Instances are copied to the worker, so they hold plain data only.
abstract class WorkerJob<T> {
  /// Const constructor for subclasses.
  const WorkerJob();

  /// Runs on the worker isolate. A thrown error reaches the caller.
  T run();
}

/// A job handed to [WorkerPool.submit].
final class WorkerTask<T> {
  WorkerTask._(this._job, this._queue);

  final WorkerJob<T> _job;
  final WorkQueue<WorkerTask<Object?>> _queue;
  final Completer<T?> _completer = Completer<T?>();

  /// The result, or null when the task was cancelled before it started.
  Future<T?> get result => _completer.future;

  /// Moves a queued background job to the end of the urgent queue.
  void promote() => _queue.promote(this);

  /// Drops the task if it has not started. Returns whether it did.
  bool cancel() {
    if (!_queue.remove(this)) return false;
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

  final _queue = WorkQueue<WorkerTask<Object?>>();
  final List<_Worker> _idle = <_Worker>[];
  int _workers = 0;

  /// Queues [job].
  WorkerTask<T> submit<T>(WorkerJob<T> job, {WorkPriority priority = WorkPriority.normal}) {
    final WorkerTask<T> task = WorkerTask<T>._(job, _queue);
    _queue.add(task, priority);
    _pump();
    return task;
  }

  void _pump() {
    while (_idle.isNotEmpty && _queue.isNotEmpty) {
      _run(_idle.removeLast(), _queue.removeFirst());
    }
    if (_queue.isNotEmpty && _workers < size) {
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
        while (_queue.isNotEmpty) {
          _queue.removeFirst()._completer.completeError(error, stack);
        }
      }
      return;
    }
    _pump();
  }

  Future<void> _run(_Worker worker, WorkerTask<Object?> task) async {
    try {
      task._completer.complete(await worker.run(task._job));
    } catch (error, stack) {
      task._completer.completeError(error, stack);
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

  Future<Object?> run(WorkerJob<Object?> job) async {
    final ReceivePort reply = ReceivePort();
    _commands.send((job, reply.sendPort));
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
      final (WorkerJob<Object?> job, SendPort reply) = message! as (WorkerJob<Object?>, SendPort);
      try {
        reply.send((job.run(), null, null));
      } catch (error, stack) {
        reply.send((null, error, stack.toString()));
      }
    });
  }
}
