import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late _RecordingPlatform platform;

  setUp(() {
    final FlutterPdfViewPlatform previous = FlutterPdfViewPlatform.instance;
    addTearDown(() => FlutterPdfViewPlatform.instance = previous);
    FlutterPdfViewPlatform.instance = platform = _RecordingPlatform();
  });

  group('page widgets', () {
    test('are supported where the platform says so', () {
      expect(PDFView.arePageWidgetsSupported(), isTrue);
      FlutterPdfViewPlatform.instance = MethodChannelFlutterPdfView();
      expect(PDFView.arePageWidgetsSupported(), isFalse);
    });

    testWidgets('the builder reaches the viewer, and the one of every rebuild', (
      WidgetTester tester,
    ) async {
      List<PdfPageWidget> first(BuildContext context, int page) => const <PdfPageWidget>[];
      List<PdfPageWidget> second(BuildContext context, int page) => const <PdfPageWidget>[];
      await tester.pumpWidget(PDFView(filePath: 'test.pdf', pageWidgetsBuilder: first));
      await tester.pump();
      expect(platform.callbacks.single.pageWidgetsBuilder, first);
      await tester.pumpWidget(PDFView(filePath: 'test.pdf', pageWidgetsBuilder: second));
      await tester.pump();
      expect(platform.controller.callbacks.last.pageWidgetsBuilder, second);
    });
  });

  group('selection actions', () {
    testWidgets('send their titles, and new ones without a new view', (WidgetTester tester) async {
      PdfSelectionAction action(String title) =>
          PdfSelectionAction(title: title, onPressed: (_) {});
      await tester.pumpWidget(
        PDFView(
          filePath: 'test.pdf',
          selectionActions: <PdfSelectionAction>[action('Highlight'), action('Define')],
        ),
      );
      await tester.pump();
      expect(platform.created.single.settings.selectionActions, <String>['Highlight', 'Define']);
      await tester.pumpWidget(
        PDFView(filePath: 'test.pdf', selectionActions: <PdfSelectionAction>[action('Define')]),
      );
      await tester.pump();
      expect(platform.created, hasLength(1));
      expect(platform.controller.updates.last, <String, dynamic>{
        'selectionActions': <String>['Define'],
      });
    });

    testWidgets('the chosen one gets the selection, also with copying off', (
      WidgetTester tester,
    ) async {
      final List<String> pressed = <String>[];
      PdfSelectionAction action(String title) => PdfSelectionAction(
        title: title,
        onPressed: (PdfSelection selection) => pressed.add('$title ${selection.text}'),
      );
      await tester.pumpWidget(
        PDFView(
          filePath: 'test.pdf',
          enableCopy: false,
          selectionActions: <PdfSelectionAction>[action('Highlight'), action('Define')],
        ),
      );
      await tester.pump();
      const PdfSelection selection = PdfSelection(text: 'brave', areas: <PdfTextArea>[]);
      final SelectionActionCallback report = platform.controller.callbacks.last.onSelectionAction!;
      report(1, 'Define', selection);
      expect(pressed, <String>['Define brave']);
    });

    testWidgets('the one on the menu runs, also after the actions changed', (
      WidgetTester tester,
    ) async {
      final List<String> pressed = <String>[];
      PdfSelectionAction action(String title, String name) =>
          PdfSelectionAction(title: title, onPressed: (_) => pressed.add(name));
      await tester.pumpWidget(
        PDFView(
          filePath: 'test.pdf',
          selectionActions: <PdfSelectionAction>[
            action('Define', 'define'),
            action('Mark', 'first mark'),
            action('Mark', 'second mark'),
          ],
        ),
      );
      await tester.pump();
      const PdfSelection selection = PdfSelection(text: 'brave', areas: <PdfTextArea>[]);
      final SelectionActionCallback report = platform.controller.callbacks.last.onSelectionAction!;
      report(1, 'Define', selection);
      report(7, 'Define', selection);
      report(2, 'Mark', selection);
      report(0, 'Removed', selection);
      expect(pressed, <String>['define', 'define', 'second mark']);
    });
  });
}

class _RecordingPlatform extends FlutterPdfViewPlatform implements PdfPageWidgetsPlatform {
  final List<PdfViewCreationParams> created = <PdfViewCreationParams>[];
  final List<PdfViewCallbacks> callbacks = <PdfViewCallbacks>[];
  final _RecordingController controller = _RecordingController();

  @override
  Widget buildView({
    Key? key,
    required PdfViewCreationParams creationParams,
    required PdfViewCallbacks callbacks,
    required void Function(PdfViewPlatformController controller) onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    TextDirection layoutDirection = TextDirection.ltr,
  }) {
    if (created.isEmpty) {
      created.add(creationParams);
      this.callbacks.add(callbacks);
      controller.callbacks.add(callbacks);
      onPlatformViewCreated(controller);
    }
    return SizedBox(key: key);
  }
}

class _RecordingController implements PdfViewPlatformController {
  final List<PdfViewCallbacks> callbacks = <PdfViewCallbacks>[];
  final List<Map<String, dynamic>> updates = <Map<String, dynamic>>[];

  @override
  void updateCallbacks(PdfViewCallbacks callbacks) => this.callbacks.add(callbacks);

  @override
  Future<void> updateSettings(Map<String, dynamic> updates) async => this.updates.add(updates);

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
