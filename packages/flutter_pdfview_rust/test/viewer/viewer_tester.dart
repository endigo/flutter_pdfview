import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/flutter_pdfview_rust.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewer_services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

/// Shows a viewer over a fake engine and records everything it reports.
///
/// The view is 400 x 600 and so are the default pages, so that at zoom 1 a
/// point on page 0 is a pixel in the view.
class ViewerTester {
  ViewerTester(this.tester, {FakeEngine? engine, FakeDecoder? decoder, this.pageWidgets})
    : engine = engine ?? FakeEngine(),
      decoder = decoder ?? FakeDecoder();

  final WidgetTester tester;
  final FakeEngine engine;
  final FakeDecoder decoder;
  final List<String> events = <String>[];
  final List<Uri> opened = <Uri>[];
  PdfViewPlatformController? controller;
  VoidCallback? onRender;
  VoidCallback? onLoadComplete;
  VoidCallback? onPageError;
  VoidCallback? onPageChanged;
  VoidCallback? onDraw;
  late PdfEngine Function() createEngine = () => engine;

  /// The app's widgets on the pages, if any.
  final PdfPageWidgetsBuilder? pageWidgets;

  /// The selection actions chosen.
  final List<(int, String, PdfSelection)> selectionActions = <(int, String, PdfSelection)>[];

  static const Size viewSize = Size(400, 600);

  late final PdfViewCallbacks callbacks = PdfViewCallbacks(
    onRender: (int? pages) {
      events.add('render $pages');
      onRender?.call();
    },
    onLoadComplete: (int? pages) {
      events.add('load $pages');
      onLoadComplete?.call();
    },
    onPageChanged: (int? page, int? total) {
      events.add('page $page/$total');
      onPageChanged?.call();
    },
    onError: (dynamic error) => events.add('error $error'),
    onPageError: (int? page, dynamic error) {
      events.add('pageError $page $error');
      onPageError?.call();
    },
    onPasswordRequired: (PDFPasswordFailure failure) => events.add('password ${failure.name}'),
    onLinkHandler: (String? uri) => events.add('link $uri'),
    onDraw: (double x, double y, double scale) {
      draws.add((x, y, scale));
      onDraw?.call();
    },
    onTap: () => events.add('tap'),
    onPageTap: (int page, Offset position) => pageTaps.add((page, position)),
    onTextSelectionChanged: (String? text) => events.add('selection $text'),
    onSearchResultChanged: (int index, int total) => events.add('search $index/$total'),
    onSelectionAction: (int index, String title, PdfSelection selection) =>
        selectionActions.add((index, title, selection)),
    pageWidgetsBuilder: pageWidgets,
  );

  final List<(int, Offset)> pageTaps = <(int, Offset)>[];

  final List<(double, double, double)> draws = <(double, double, double)>[];

  Widget build({
    PdfViewSettings? settings,
    PdfViewCreationParams? params,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    Key? key,
  }) {
    final FlutterPdfViewRust platform = FlutterPdfViewRust(
      services: ViewerServices(
        createEngine: () => createEngine(),
        decodePixels: decoder.call,
        openUrl: (Uri url) async {
          opened.add(url);
          return true;
        },
      ),
    );
    return platform.buildView(
      key: key,
      creationParams:
          params ??
          PdfViewCreationParams(
            pdfData: Uint8List.fromList(<int>[1]),
            settings: settings ?? PdfViewSettings(),
          ),
      callbacks: callbacks,
      gestureRecognizers: gestureRecognizers,
      onPlatformViewCreated: (PdfViewPlatformController value) {
        events.add('created');
        controller = value;
      },
    );
  }

  Future<void> pump({
    PdfViewSettings? settings,
    PdfViewCreationParams? params,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    bool disableAnimations = false,
    bool settle = true,
    double devicePixelRatio = 1,
    Widget Function(Widget viewer)? wrap,
  }) async {
    tester.view.devicePixelRatio = devicePixelRatio;
    tester.view.physicalSize = viewSize * devicePixelRatio;
    addTearDown(tester.view.reset);
    final Widget viewer = build(
      settings: settings,
      params: params,
      gestureRecognizers: gestureRecognizers,
    );
    await tester.pumpWidget(
      Builder(
        builder: (BuildContext context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disableAnimations),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: wrap?.call(viewer) ?? viewer,
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<Offset> position() => controller!.getPosition();

  Future<double> scale() => controller!.getScale();

  Future<int?> page() => controller!.getCurrentPage();

  /// Searches while time goes on: a search that takes long pauses for frames,
  /// and in a test only pumping ends that pause.
  Future<List<PdfTextMatch>> search(String query, {bool caseSensitive = false}) async {
    final Future<List<PdfTextMatch>> matches = controller!.searchText(
      query,
      caseSensitive: caseSensitive,
    );
    await tester.pumpAndSettle();
    return matches;
  }

  /// Lets a tap be told apart from a double tap.
  Future<void> waitForDoubleTap() =>
      tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 10));

  Future<void> scroll(Offset delta, {Offset at = const Offset(200, 300)}) async {
    await tester.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: delta));
    await tester.pumpAndSettle();
  }

  /// Gives the viewer the keyboard, as a click in it does.
  Future<void> focus() async {
    final Finder focus = find.byWidgetPredicate(
      (Widget widget) => widget is Focus && widget.focusNode?.debugLabel == 'PDF viewer',
    );
    tester.widget<Focus>(focus).focusNode!.requestFocus();
    await tester.pump();
  }

  /// Presses [key] with the viewer focused.
  Future<void> press(LogicalKeyboardKey key, {List<LogicalKeyboardKey> holding = const []}) async {
    await focus();
    for (final LogicalKeyboardKey modifier in holding) {
      await tester.sendKeyDownEvent(modifier);
    }
    await tester.sendKeyEvent(key);
    for (final LogicalKeyboardKey modifier in holding.reversed) {
      await tester.sendKeyUpEvent(modifier);
    }
    await tester.pumpAndSettle();
  }

  Future<void> mouseDrag(Offset from, Offset to) async {
    final TestGesture mouse = await tester.startGesture(from, kind: ui.PointerDeviceKind.mouse);
    await tester.pump();
    await mouse.moveTo(Offset.lerp(from, to, 0.5)!);
    await tester.pump();
    await mouse.moveTo(to);
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
  }

  /// Records what is written to the clipboard.
  List<String> recordClipboard() {
    final List<String> copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map<Object?, Object?>)['text']! as String);
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return copied;
  }
}
