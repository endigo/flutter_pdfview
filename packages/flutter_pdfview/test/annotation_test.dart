import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';

const int _viewId = 31;

const PdfHighlight below = PdfHighlight(
  id: 'below',
  pageIndex: 1,
  rects: <Rect>[Rect.fromLTRB(0, 0, 100, 100)],
);
const PdfMarker above = PdfMarker(id: 'above', pageIndex: 1, position: Offset(50, 50), radius: 10);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<String>> tap(int page, Offset at, {bool withPageTap = true}) async {
    final List<String> events = <String>[];
    final PDFViewController controller = PDFViewController.test(
      _viewId,
      PDFView(
        filePath: 'test.pdf',
        annotations: const <PdfAnnotation>[below, above],
        onPageTap: withPageTap
            ? (int page, Offset position) => events.add('page $page ${position.dx}')
            : null,
        onAnnotationTap: (PdfAnnotation annotation) => events.add(annotation.id),
      ),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'plugins.endigo.io/pdfview_$_viewId',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('onPageTap', <String, Object?>{'page': page, 'x': at.dx, 'y': at.dy}),
      ),
      null,
    );
    controller.dispose();
    return events;
  }

  test('a tap reports the uppermost annotation', () async {
    expect(await tap(1, const Offset(50, 50)), <String>['above']);
    expect(await tap(0, const Offset(50, 50), withPageTap: false), isEmpty);
    expect(await tap(0, const Offset(50, 50)), <String>['page 0 50.0']);
  });

  test('what is under the finger wins over what is beside it', () async {
    // 5 points beside the marker, which is drawn above the highlight.
    expect(await tap(1, const Offset(65, 50)), <String>['below']);
    expect(await tap(1, const Offset(106, 10)), <String>['below']);
    expect(await tap(1, const Offset(110, 10)), <String>['page 1 110.0']);
  });

  test('a mouse has to be on the mark', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(await tap(1, const Offset(100, 10)), <String>['below']);
    expect(await tap(1, const Offset(101, 10)), <String>['page 1 101.0']);
  });
}
