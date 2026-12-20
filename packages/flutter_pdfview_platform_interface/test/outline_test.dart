import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _channel = MethodChannel('plugins.endigo.io/pdfview_12');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MethodChannelPdfViewController controller;

  void mockPlatform(Object? Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      (MethodCall call) async => handler(call),
    );
  }

  setUp(() => controller = MethodChannelPdfViewController(12, const PdfViewCallbacks()));

  tearDown(() {
    controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      null,
    );
  });

  const List<PdfOutlineEntry> outline = <PdfOutlineEntry>[
    PdfOutlineEntry(
      title: 'One',
      children: <PdfOutlineEntry>[
        PdfOutlineEntry(title: 'One and a half', pageIndex: 3, target: Offset(40, 12.5)),
      ],
    ),
    PdfOutlineEntry(title: 'Site', uri: 'https://example.com'),
  ];

  test('decodes the tree', () async {
    mockPlatform((MethodCall call) {
      return switch (call.method) {
        'isOutlineSupported' => true,
        'getOutline' => <Object?>[for (final PdfOutlineEntry entry in outline) entry.toMap()],
        _ => null,
      };
    });
    expect(await controller.isOutlineSupported(), isTrue);
    final List<PdfOutlineEntry> read = await controller.getOutline();
    expect(read, outline);
    expect(read.first.children.single.target, const Offset(40, 12.5));
    expect(() => read.add(outline.first), throwsUnsupportedError, reason: 'it is immutable');
  });

  test('an empty outline is not an error', () async {
    mockPlatform((_) => <Object?>[]);
    expect(await controller.getOutline(), isEmpty);
  });

  test('a native side without the methods is unsupported', () async {
    mockPlatform((_) => throw MissingPluginException());
    expect(await controller.isOutlineSupported(), isFalse);
    await expectLater(controller.getOutline(), throwsUnsupportedError);
  });

  test('other failures are passed on', () async {
    mockPlatform((_) => throw PlatformException(code: 'INVALID_STATE'));
    await expectLater(controller.getOutline(), throwsA(isA<PlatformException>()));
  });
}
