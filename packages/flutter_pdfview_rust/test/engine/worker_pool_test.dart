@TestOn('vm')
library;

import 'package:flutter_pdfview_rust/src/engine/ffi/worker_pool.dart';
import 'package:flutter_pdfview_rust/src/engine/work_queue.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Job extends WorkerJob<String> {
  const _Job(this.name);

  final String name;

  @override
  String run() => name;
}

void main() {
  test('a queued fit overtakes searches exactly once when promoted', () async {
    final pool = WorkerPool(1);
    final idle = pool.submit(const _Job('idle'), priority: WorkPriority.background);
    final cancelled = pool.submit(const _Job('cancelled'), priority: WorkPriority.background);
    cancelled.promote();
    expect(cancelled.cancel(), isTrue);
    expect(cancelled.cancel(), isFalse);
    final search = pool.submit(const _Job('search'));
    final fit = pool.submit(const _Job('fit'), priority: WorkPriority.background);
    final trim = pool.submit(const _Job('trim'), priority: WorkPriority.urgent);
    fit
      ..promote()
      ..promote();
    final visible = pool.submit(const _Job('visible'), priority: WorkPriority.urgent);
    final order = <String?>[];
    await Future.wait([
      for (final task in [idle, search, fit, trim, visible]) task.result.then(order.add),
    ]);
    expect(order, ['trim', 'fit', 'visible', 'search', 'idle']);
    expect(await cancelled.result, isNull);
    expect(fit.cancel(), isFalse);
  });
}
