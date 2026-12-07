import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

/// Regression coverage for [#250](https://github.com/endigo/flutter_pdfview/issues/250),
/// [#272](https://github.com/endigo/flutter_pdfview/issues/272) (top alignment) and the
/// Dart side of the setPage placement surface used by
/// [#197](https://github.com/endigo/flutter_pdfview/issues/197).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final TargetPlatformVariant iOS = TargetPlatformVariant.only(TargetPlatform.iOS);

  late List<Map<Object?, Object?>> created;
  late List<int> viewIds;
  late List<MethodCall> viewCalls;

  setUp(() {
    created = <Map<Object?, Object?>>[];
    viewIds = <int>[];
    viewCalls = <MethodCall>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (MethodCall call) async {
        if (call.method != 'create') {
          return null;
        }
        final Map<Object?, Object?> args = call.arguments as Map<Object?, Object?>;
        final int id = args['id']! as int;
        viewIds.add(id);

        final Uint8List? raw = args['params'] as Uint8List?;
        if (raw != null) {
          created.add(
            const StandardMessageCodec().decodeMessage(
                  ByteData.view(raw.buffer, raw.offsetInBytes, raw.lengthInBytes),
                )!
                as Map<Object?, Object?>,
          );
        }

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel('plugins.endigo.io/pdfview_$id'),
          (MethodCall viewCall) async {
            viewCalls.add(viewCall);
            return null;
          },
        );
        return 0;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      null,
    );
    for (final int id in viewIds) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('plugins.endigo.io/pdfview_$id'),
        null,
      );
    }
  });

  group('PageAlignment creation params', () {
    testWidgets('changing pageAlignment pushes updateSettings', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PDFView(filePath: 'a.pdf', pageAlignment: PageAlignment.center),
          ),
        ),
      );
      await tester.pumpAndSettle();
      viewCalls.clear();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PDFView(filePath: 'a.pdf', pageAlignment: PageAlignment.top),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(viewCalls.map((MethodCall c) => c.method), <String>['updateSettings']);
      expect(viewCalls.single.arguments, <String, Object?>{'pageAlignment': 'PageAlignment.top'});
    }, variant: iOS);
  });
}
