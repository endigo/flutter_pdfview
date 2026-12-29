import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import 'page_semantics.dart';
import 'page_widgets.dart';
import 'rust_pdf_view_controller.dart';
import 'scene_painter.dart';
import 'selection_controls.dart';
import 'viewer_core.dart';
import 'viewer_gesture_recognizer.dart';
import 'viewer_input.dart';
import 'viewer_services.dart';
import 'viewer_shortcuts.dart';

/// A PDF viewer drawn by Flutter from pages the engine renders.
class RustPdfView extends StatefulWidget {
  /// Creates a viewer.
  ///
  /// As with a platform view, [creationParams] and [callbacks] are only read
  /// once; the controller passed to [onCreated] changes both later.
  const RustPdfView({
    super.key,
    required this.creationParams,
    required this.callbacks,
    required this.onCreated,
    this.gestureRecognizers,
    this.layoutDirection = TextDirection.ltr,
    this.services = const ViewerServices(),
  });

  /// The document and the initial settings.
  final PdfViewCreationParams creationParams;

  /// Receives the first events.
  final PdfViewCallbacks callbacks;

  /// Receives the controller after the first frame.
  final void Function(PdfViewPlatformController controller) onCreated;

  /// Recognizers that claim a gesture for the viewer when they win it.
  final Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers;

  /// The text direction of the app.
  final TextDirection layoutDirection;

  /// The engine and other outside dependencies.
  final ViewerServices services;

  @override
  State<RustPdfView> createState() => _RustPdfViewState();
}

class _RustPdfViewState extends State<RustPdfView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final FocusNode _focusNode = FocusNode(debugLabel: 'PDF viewer');
  late final ViewerCore _core;
  late final ViewerInput _input;
  late final ViewerShortcuts _shortcuts;
  bool _tickersEnabled = true;

  /// Changes when the gesture recognizer must be created anew.
  int _recognizerGeneration = 0;

  @override
  void initState() {
    super.initState();
    _core = ViewerCore(
      params: widget.creationParams,
      callbacks: widget.callbacks,
      services: widget.services,
      vsync: this,
    );
    _input = ViewerInput(core: _core, focusNode: _focusNode);
    _shortcuts = ViewerShortcuts(_core);
    WidgetsBinding.instance
      ..addObserver(this)
      // The app may rebuild when it gets the controller, which it must not do
      // during this build. Loading starts afterwards, so no event is missed.
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onCreated(
          RustPdfViewController(
            core: _core,
            createPainter: _createPainter,
            decodePixels: widget.services.decodePixels,
          ),
        );
        _core.start(widget.creationParams.settings.password);
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _updatePreparation(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _updatePreparation(state);

  void _updatePreparation(AppLifecycleState? state) {
    _core.renderer.preparationEnabled =
        _tickersEnabled && state != AppLifecycleState.hidden && state != AppLifecycleState.paused;
  }

  @override
  void didUpdateWidget(RustPdfView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Factories are usually created in every build, so compare what they make.
    if (!setEquals(
      _factoryTypes(oldWidget.gestureRecognizers),
      _factoryTypes(widget.gestureRecognizers),
    )) {
      _recognizerGeneration++;
    }
  }

  static Set<Type> _factoryTypes(Set<Factory<OneSequenceGestureRecognizer>>? factories) => <Type>{
    for (final Factory<OneSequenceGestureRecognizer> factory
        in factories ?? const <Factory<OneSequenceGestureRecognizer>>{})
      factory.type,
  };

  @override
  void didHaveMemoryPressure() => _core.releaseMemory();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _input.dispose();
    _core.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  ScenePainter _createPainter() => ScenePainter(
    viewport: _core.viewport,
    renderer: _core.renderer,
    content: _core.content,
    selection: _core.text.selection,
    search: _core.text.search,
    options: _core.options,
    devicePixelRatio: _core.devicePixelRatio,
    repaint: _core.repaint,
  );

  @override
  Widget build(BuildContext context) {
    _core.navigator.disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final double devicePixelRatio =
        MediaQuery.maybeDevicePixelRatioOf(context) ?? View.of(context).devicePixelRatio;
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (_, KeyEvent event) {
        if (event.logicalKey == LogicalKeyboardKey.escape && _input.menu.value != null) {
          _input.menu.value = null;
          return KeyEventResult.handled;
        }
        if (_input.menuFocusNode.hasFocus) {
          final KeyEventResult result = _shortcuts.handle(event, commandsOnly: true);
          if (result == KeyEventResult.handled) _input.menu.value = null;
          return result;
        }
        // Keys typed into a widget on a page are its own.
        if (!_focusNode.hasPrimaryFocus) return KeyEventResult.ignored;
        return _shortcuts.handle(event);
      },
      child: ValueListenableBuilder<MouseCursor>(
        valueListenable: _input.cursor,
        builder: (BuildContext context, MouseCursor cursor, Widget? child) => MouseRegion(
          cursor: cursor,
          onHover: _input.onHover,
          onExit: _input.onExit,
          child: child,
        ),
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.topLeft,
          children: <Widget>[
            Listener(
              onPointerSignal: _input.onPointerSignal,
              child: RawGestureDetector(
                key: ValueKey<int>(_recognizerGeneration),
                behavior: HitTestBehavior.opaque,
                gestures: <Type, GestureRecognizerFactory>{
                  ViewerGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<ViewerGestureRecognizer>(
                        () => ViewerGestureRecognizer(
                          handler: _input,
                          factories:
                              widget.gestureRecognizers ??
                              const <Factory<OneSequenceGestureRecognizer>>{},
                          debugOwner: this,
                        ),
                        (ViewerGestureRecognizer recognizer) => recognizer
                          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                          ..surroundingScrollAxis = Scrollable.maybeOf(context)?.position.axis,
                      ),
                  TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (TapGestureRecognizer recognizer) =>
                        recognizer.onSecondaryTapUp = (TapUpDetails details) =>
                            unawaited(_input.onSecondaryTap(details.localPosition)),
                  ),
                },
                child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    _core.layOut(constraints.biggest, devicePixelRatio);
                    return RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _createPainter(),
                        child: PageSemantics(
                          core: _core,
                          textDirection: widget.layoutDirection,
                          child: PageWidgets(
                            core: _core,
                            onPointerDown: _input.onPageWidgetPointerDown,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            SelectionControls(core: _core, input: _input),
          ],
        ),
      ),
    );
  }
}
