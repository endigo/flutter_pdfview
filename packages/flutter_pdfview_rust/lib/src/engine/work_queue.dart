import 'dart:collection';

/// Scheduling order shared by the native isolates and the web worker.
enum WorkPriority {
  /// Visible renders, memory pressure and document lifecycle operations.
  urgent,

  /// Queries such as text search.
  normal,

  /// Pages the user has not asked for.
  background,
}

/// FIFO within each priority. A preparation can become visible while queued.
final class WorkQueue<T extends Object> {
  final _queues = [for (final _ in WorkPriority.values) Queue<T>()];

  /// Whether there is work waiting.
  bool get isNotEmpty => _queues.any((queue) => queue.isNotEmpty);

  /// Queues [item] at [priority].
  void add(T item, WorkPriority priority) => _queues[priority.index].add(item);

  /// Gives an unstarted preparation the same priority as a visible render.
  void promote(T item) {
    if (_queues[WorkPriority.background.index].remove(item)) add(item, WorkPriority.urgent);
  }

  /// Cancels [item] if it has not started.
  bool remove(T item) => _queues.any((queue) => queue.remove(item));

  /// Drops matching items without changing the order of the others.
  void removeWhere(bool Function(T) test) {
    for (final queue in _queues) {
      queue.removeWhere(test);
    }
  }

  /// Takes the next item from a nonempty queue.
  T removeFirst() => _queues.firstWhere((queue) => queue.isNotEmpty).removeFirst();
}
