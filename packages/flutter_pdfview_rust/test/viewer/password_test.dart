import 'dart:async';

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/document_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

const String passwordError = 'error Password required or incorrect password.';
const List<String> loaded = <String>['page 0/5', 'render 5', 'load 5'];

class _FileEngine extends FakeEngine implements PdfFileEngine {
  final Completer<PdfFileSnapshot> reading = Completer<PdfFileSnapshot>();
  final Completer<void> started = Completer<void>();

  @override
  Future<PdfFileSnapshot> snapshotFile(String path) {
    started.complete();
    return reading.future;
  }

  @override
  Future<PdfEngineDocument> openFile(String path, {String? password}) => fail('reopened path');
}

class _Snapshot implements PdfFileSnapshot {
  int opens = 0;
  int closes = 0;

  @override
  Future<PdfEngineDocument> open({String? password}) async {
    opens++;
    throw const PdfEngineException(PdfEngineError.passwordMissing);
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

void main() {
  for (final bool pending in <bool>[true, false]) {
    test('dispose releases the file snapshot with read pending=$pending', () async {
      final _FileEngine engine = _FileEngine();
      final _Snapshot snapshot = _Snapshot();
      final DocumentSession session = DocumentSession(
        params: PdfViewCreationParams(filePath: 'locked.pdf', settings: PdfViewSettings()),
        createEngine: () => engine,
        onOpened: (_) => fail('unexpected open'),
        onFailed: (_, failure) => expect(failure, PDFPasswordFailure.missing),
      );
      final Future<bool> attempt = session.open(null);
      await engine.started.future;
      if (pending) session.dispose();
      engine.reading.complete(snapshot);
      expect(await attempt, isFalse);
      if (!pending) {
        expect(snapshot.closes, 0);
        session.dispose();
      }
      await Future<void>.delayed(Duration.zero);
      expect(snapshot.closes, 1);
      expect(snapshot.opens, pending ? 0 : 1);
    });
  }

  testWidgets('asks for a password, then unlocks in place', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(password: 'hunter2'));
    await viewer.pump();
    expect(viewer.events, <String>['created', 'password missing', passwordError]);

    viewer.events.clear();
    expect(await viewer.controller!.unlock('wrong'), isFalse);
    expect(viewer.events, <String>['password incorrect', passwordError]);

    viewer.events.clear();
    expect(await viewer.controller!.unlock('hunter2'), isTrue);
    await tester.pumpAndSettle();
    expect(viewer.events, loaded);
    expect(viewer.engine.openedWith, <String?>[null, 'wrong', 'hunter2']);
  });

  testWidgets('a password given up front is used', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(password: 'hunter2'));
    await viewer.pump(settings: PdfViewSettings(password: 'hunter2'));
    expect(viewer.events.skip(1), loaded);
  });

  testWidgets('an empty password counts as none', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(password: 'hunter2'));
    await viewer.pump(settings: PdfViewSettings(password: ''));
    expect(viewer.events, contains('password missing'));
  });

  testWidgets('a rebuild with a new password unlocks', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester, engine: FakeEngine(password: 'hunter2'));
    await viewer.pump(settings: PdfViewSettings(password: 'wrong'));
    expect(viewer.events, contains('password incorrect'));
    viewer.events.clear();
    await viewer.controller!.updateSettings(<String, dynamic>{'password': 'hunter2'});
    await tester.pumpAndSettle();
    expect(viewer.events, loaded);

    viewer.events.clear();
    await viewer.controller!.updateSettings(<String, dynamic>{'password': null});
    await tester.pumpAndSettle();
    expect(viewer.events, isEmpty);
    expect(await viewer.controller!.getPageCount(), 5);
  });

  testWidgets('unlocking an open document starts it over', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    await viewer.controller!.setPage(3);
    await viewer.controller!.setScale(2);
    await tester.pumpAndSettle();
    viewer.events.clear();
    expect(await viewer.controller!.unlock('anything'), isTrue);
    await tester.pumpAndSettle();
    expect(viewer.events, <String>['page 0/5', 'render 5']);
    expect(await viewer.scale(), 1);
    expect(viewer.engine.documents, hasLength(1));
  });

  testWidgets('a newer attempt replaces one that is still running', (WidgetTester tester) async {
    final FakeEngine engine = FakeEngine(password: 'hunter2')..openGate = Completer<void>();
    final ViewerTester viewer = ViewerTester(tester, engine: engine);
    await viewer.pump();
    final Future<bool> first = viewer.controller!.unlock('wrong');
    final Future<bool> second = viewer.controller!.unlock('hunter2');
    await tester.pump();
    engine.openGate!.complete();
    expect(await first, isFalse);
    expect(await second, isTrue);
    await tester.pumpAndSettle();
    expect(viewer.events, <String>['created', ...loaded]);
  });
}
