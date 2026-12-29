@TestOn('vm')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:flutter_pdfview_rust/src/engine/ffi/idle_release.dart';
import 'package:flutter_pdfview_rust/src/engine/ffi/worker_pool.dart';
import 'package:flutter_test/flutter_test.dart';

class _Probe extends WorkerJob<bool> {
  const _Probe(this.events, {this.supported = true, this.delay = Duration.zero});

  final SendPort events;
  final bool supported;
  final Duration delay;

  @override
  bool run() {
    events.send(Isolate.current.controlPort);
    if (delay > Duration.zero) sleep(delay);
    return supported;
  }
}

void main() {
  late ReceivePort events;
  late List<SendPort> calls;

  setUp(() {
    calls = [];
    events = ReceivePort()..listen((message) => calls.add(message as SendPort));
    addTearDown(events.close);
  });

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> expectCall(int count) async {
    for (int n = 0; n < 200 && calls.length < count; n++) {
      await wait(10);
    }
    expect(calls, hasLength(count));
    expect(calls.last, isNot(Isolate.current.controlPort));
  }

  test('small frees accumulate, a new open and cached scrolling postpone release', () async {
    final idle = IdleRelease(_Probe(events.sendPort));
    idle
      ..begin()
      ..end(bytes: 6 << 20);
    await wait(350);
    expect(calls, isEmpty);
    idle
      ..begin()
      ..end(bytes: 2 << 20);
    await wait(160);
    idle.begin();
    await wait(350);
    expect(calls, isEmpty);
    idle.end();
    await wait(160);
    idle.defer();
    await wait(160);
    expect(calls, isEmpty);
    await expectCall(1);
    idle
      ..begin()
      ..end(bytes: 1 << 20);
    await wait(900);
    expect(calls, hasLength(1));
  });

  test('trim and close coalesce behind the last upload across documents', () async {
    final idle = IdleRelease(_Probe(events.sendPort));
    idle
      ..begin()
      ..begin()
      ..end(droppedCache: true)
      ..begin()
      ..end(droppedCache: true);
    await wait(350);
    expect(calls, isEmpty);
    idle.end();
    await expectCall(1);
    await wait(800);
    expect(calls, hasLength(1));
  });

  test('running release leaves the draw pool free and preserves new work', () async {
    final idle = IdleRelease(_Probe(events.sendPort, delay: const Duration(milliseconds: 350)));
    idle
      ..begin()
      ..end(bytes: 16 << 20);
    await expectCall(1);
    final firstWorker = calls.single;
    idle.begin();
    await WorkerPool(1).submit(_Probe(events.sendPort)).result;
    idle.end(bytes: 16 << 20);
    await expectCall(2);
    expect(calls.last, isNot(firstWorker));
    await wait(800);
    expect(calls, hasLength(2));
    await expectCall(3);
    expect(calls.last, firstWorker);
  });

  test('an unsupported allocator is tried only once', () async {
    final idle = IdleRelease(_Probe(events.sendPort, supported: false));
    idle
      ..begin()
      ..end(droppedCache: true);
    await expectCall(1);
    idle
      ..begin()
      ..end(droppedCache: true);
    await wait(900);
    expect(calls, hasLength(1));
  });

  test('other operating systems skip bionic', () {
    if (!Platform.isAndroid) expect(const AndroidPurge().run(), isFalse);
  });
}
