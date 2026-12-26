import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'page_layout.dart';
import 'page_text.dart';
import 'scroll_indicators.dart';
import 'viewer_core.dart';
import 'viewer_gesture_recognizer.dart';
import 'viewport_model.dart';

enum _Drag { none, pan, select, verticalIndicator, horizontalIndicator }

/// Turns pointer input into scrolling, zooming, selecting and link taps.
class ViewerInput implements ViewerGestureHandler {
  /// Creates the input handling of [core]. [focusNode] gets the focus when the
  /// user interacts with the viewer.
  ViewerInput({required this.core, required this.focusNode}) {
    core.viewport.addListener(_updateCursor);
    core.content.addListener(_updateCursor);
  }

  /// The viewer to control.
  final ViewerCore core;

  /// Receives the keyboard.
  final FocusNode focusNode;

  /// The mouse cursor for what is under the pointer.
  final ValueNotifier<MouseCursor> cursor = ValueNotifier<MouseCursor>(SystemMouseCursors.basic);

  /// Where the menu of a right click is open, or null.
  final ValueNotifier<Offset?> menu = ValueNotifier<Offset?>(null);

  /// Has the focus while a button of the selection's menu has it.
  final FocusNode menuFocusNode = FocusNode(debugLabel: 'PDF selection menu');

  /// Whether the user is dragging something.
  final ValueNotifier<bool> dragging = ValueNotifier<bool>(false);

  _Drag _drag = _Drag.none;
  bool _touchDrag = false;
  int _startPage = 0;
  Offset _startOffset = Offset.zero;

  /// How far the fingers have scrolled since the drag began, or null once they
  /// have zoomed: what follows a pinch is not a swipe.
  Offset? _travel;
  Offset _pointer = Offset.zero;
  Offset? _hover;
  bool _stoppedMotion = false;
  bool _lastTapStoppedMotion = false;

  /// Whether the last pointer that went down did so on one of the app's
  /// widgets on a page, and whether the one before that did.
  bool _downOnPageWidget = false;
  bool _pageWidgetHit = false;

  /// Where the last tap hit a page, or null if it was beside them.
  PagePoint? _tappedPoint;
  double _pageTurn = 0;
  Timer? _pageTurnPause;

  // -------------------------------------------------------------- gestures

  @override
  bool canDrag(PointerDeviceKind kind) =>
      core.options.enableSwipe ||
      (kind == PointerDeviceKind.mouse && core.options.enableTextSelection);

  @override
  bool get canLongPress => core.options.enableTextSelection && !_downOnPageWidget;

  /// A pointer went down on one of the app's widgets on a page. Comes just
  /// before [onPointerDown] for the same pointer.
  void onPageWidgetPointerDown(PointerDownEvent event) {
    // The viewer only follows the primary button.
    if (event.buttons == kPrimaryButton) _pageWidgetHit = true;
  }

  @override
  bool get isOnPageWidget => _downOnPageWidget;

  @override
  void onPointerDown() {
    _downOnPageWidget = _pageWidgetHit;
    _pageWidgetHit = false;
    menu.value = null;
    _stoppedMotion = core.motion.isActive;
    core.motion.stop();
  }

  @override
  bool canDoubleTap(Offset position, PointerDeviceKind kind) =>
      kind == PointerDeviceKind.mouse ? _canSelectWord(position) : core.options.enableDoubleTap;

  bool _canSelectWord(Offset position) {
    if (!core.options.enableTextSelection) return false;
    final PagePoint? at = core.viewport.hitTest(position);
    if (at == null) return false;
    final text = core.content.textOf(at.page);
    final bool notLoaded = text == null;
    return notLoaded || text.characterAt(at.point, slop: wordSlop) != null;
  }

  @override
  void onTapUp(Offset position, PointerDeviceKind kind) {
    focusNode.requestFocus();
    // Stopping a fling is not meant as a tap on what happens to be there.
    _lastTapStoppedMotion = _stoppedMotion;
    if (_lastTapStoppedMotion) return;
    core.text.clearSelection();
    final PagePoint? at = core.viewport.hitTest(position);
    _tappedPoint = at;
    if (at != null) unawaited(core.links.followAt(at));
  }

  @override
  void onSingleTap() {
    if (!_lastTapStoppedMotion) core.reportTap(_tappedPoint);
  }

  @override
  void onDoubleTap(Offset position, PointerDeviceKind kind) {
    if (kind == PointerDeviceKind.mouse) {
      _selectWord(position, byTouch: false);
    } else if (core.options.enableDoubleTap) {
      core.navigator.toggleZoom(position);
    }
  }

  void _selectWord(Offset position, {required bool byTouch}) {
    final PagePoint? at = core.viewport.hitTest(position);
    if (at != null && core.options.enableTextSelection) {
      unawaited(core.text.selectWord(at, byTouch: byTouch));
    }
  }

  /// Opens the menu for the text at [position], where the user right-clicked.
  Future<void> onSecondaryTap(Offset position) async {
    // A browser opens its own menu, unless the app has turned that off.
    if (!core.options.enableTextSelection || (kIsWeb && BrowserContextMenu.enabled)) return;
    focusNode.requestFocus();
    core.motion.stop();
    menu.value = null;
    final PagePoint? at = core.viewport.hitTest(position);
    if (at == null) return;
    if (!core.text.isSelected(at)) await core.text.selectWord(at);
    if (!core.isDisposed) menu.value = position;
  }

  @override
  void onLongPressStart(Offset position) {
    focusNode.requestFocus();
    _drag = _Drag.select;
    dragging.value = true;
    _pointer = position;
    if (defaultTargetPlatform == TargetPlatform.android) unawaited(HapticFeedback.vibrate());
    _selectWord(position, byTouch: true);
  }

  @override
  void onLongPressMove(Offset position) => _extendSelection(position, edge: 32);

  @override
  void onLongPressEnd() => _endDrag();

  /// A finger went down on the handle at the start or end of the selection.
  void onHandleDown({required bool start}) {
    core.motion.stop();
    if (!core.text.grabHandle(start: start)) return;
    _drag = _Drag.select;
    dragging.value = true;
  }

  /// The handle is dragged to the text at [position].
  void onHandleMove(Offset position) {
    if (_drag == _Drag.select) _extendSelection(position, edge: 32);
  }

  /// The handle was let go.
  void onHandleUp() => _endDrag();

  @override
  void onDragStart(Offset origin, PointerDeviceKind kind) {
    focusNode.requestFocus();
    _startPage = core.viewport.layout == null ? 0 : core.viewport.currentPage;
    _startOffset = core.viewport.offset;
    _touchDrag = kind == PointerDeviceKind.touch;
    _travel = Offset.zero;
    _drag = _Drag.pan;
    dragging.value = true;
    if (kind != PointerDeviceKind.mouse) return;
    if (core.options.showScrollIndicators && core.options.enableSwipe) {
      final ScrollIndicators indicators = ScrollIndicators(core.viewport);
      if (indicators.hitsVertical(origin)) {
        _drag = _Drag.verticalIndicator;
        return;
      }
      if (indicators.hitsHorizontal(origin)) {
        _drag = _Drag.horizontalIndicator;
        return;
      }
    }
    final PagePoint? at = core.viewport.nearestPage(origin);
    if (core.options.enableTextSelection && at != null && !_downOnPageWidget) {
      _drag = _Drag.select;
      unawaited(core.text.startSelection(at));
    }
  }

  @override
  void onDragUpdate(Offset position, Offset delta, double scale) {
    final ViewportModel viewport = core.viewport;
    if (viewport.layout == null) return;
    switch (_drag) {
      case _Drag.none:
        break;
      case _Drag.select:
        _extendSelection(position, edge: 0);
      case _Drag.verticalIndicator || _Drag.horizontalIndicator:
        final bool vertical = _drag == _Drag.verticalIndicator;
        viewport.scrollTo(
          viewport.offset + ScrollIndicators(viewport).scrollDelta(delta, vertical: vertical),
        );
      case _Drag.pan:
        _travel = scale == 1 && _travel != null ? _travel! - delta : null;
        if (scale != 1) viewport.zoomTo(viewport.zoom * scale, position);
        if (core.options.enableSwipe) _pan(-delta);
    }
  }

  void _pan(Offset delta) {
    final ViewportModel viewport = core.viewport;
    Offset target = viewport.offset + delta;
    if (viewport.layout!.paged) {
      // One drag turns at most one page, or none if it only jumps at the end.
      final PageLayout layout = viewport.layout!;
      final int reach = core.options.swipeJumps ? 0 : 1;
      final double min = layout.restRange(layout.neighbor(_startPage, -reach), viewport.zoom).min;
      final double max = layout.restRange(layout.neighbor(_startPage, reach), viewport.zoom).max;
      target = Offset(target.dx.clamp(min, max), target.dy);
    }
    viewport.scrollTo(target);
  }

  @override
  void onDragEnd(Offset velocity) {
    if (_drag == _Drag.pan && core.options.enableSwipe) {
      final Offset? travel = _travel;
      final bool jumped =
          core.options.swipeJumps &&
          travel != null &&
          core.viewport.layout != null &&
          core.navigator.swipeToPage(start: _startOffset, travel: travel, velocity: -velocity);
      if (!jumped) core.navigator.release(startPage: _startPage, velocity: -velocity);
    }
    if (_drag == _Drag.pan && _touchDrag && _travel == null && !core.motion.isActive) {
      core.settleZoom();
    }
    _endDrag();
  }

  void _endDrag() {
    if (_drag == _Drag.select) core.motion.stop();
    _drag = _Drag.none;
    dragging.value = false;
  }

  void _extendSelection(Offset position, {required double edge}) {
    _pointer = position;
    _extendToPointer();
    if (_edgeVelocity(edge) != Offset.zero && !core.motion.isActive) {
      core.motion.autoScroll(() => _edgeVelocity(edge), _extendToPointer);
    }
  }

  void _extendToPointer() {
    final PagePoint? at = core.viewport.nearestPage(_pointer);
    if (at != null) core.text.extendSelection(at);
  }

  /// How fast to scroll for a selection that is dragged past the [edge].
  Offset _edgeVelocity(double edge) {
    if (_drag != _Drag.select || !core.options.enableSwipe) return Offset.zero;
    double beyond(double value, double extent) => value < edge
        ? value - edge
        : value > extent - edge
        ? value - extent + edge
        : 0;
    final Size size = core.viewport.size;
    final Offset velocity =
        Offset(beyond(_pointer.dx, size.width), beyond(_pointer.dy, size.height)) * 10;
    return core.navigator.offsetAfter(velocity) == core.viewport.offset ? Offset.zero : velocity;
  }

  // ------------------------------------------------------- wheel and hover

  /// Handles the mouse wheel and the pinches a browser reports.
  ///
  /// Registers only for what it will use, so that a scrollable around the
  /// viewer takes over at the end of the document.
  void onPointerSignal(PointerSignalEvent event) {
    if (core.viewport.layout == null) return;
    menu.value = null;
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (event is PointerScrollInertiaCancelEvent) {
      core.motion.stop();
    } else if (event is PointerScaleEvent) {
      _register(event, () => core.navigator.zoomBy(event.scale, event.localPosition));
    } else if (event is PointerScrollEvent) {
      if (keyboard.isControlPressed || keyboard.isMetaPressed) {
        final double factor = math.exp(-event.scrollDelta.dy / 200);
        _register(event, () => core.navigator.zoomBy(factor, event.localPosition));
      } else if (core.options.enableSwipe) {
        _onScroll(event, shift: keyboard.isShiftPressed);
      }
    }
  }

  void _register(PointerSignalEvent event, VoidCallback handle) {
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      // Keeps a browser from also scrolling or zooming the page.
      event.respond(allowPlatformDefault: false);
      handle();
    });
  }

  void _onScroll(PointerScrollEvent event, {required bool shift}) {
    Offset delta = event.scrollDelta;
    if (shift && delta.dx == 0) delta = Offset(delta.dy, 0);
    final ViewportModel viewport = core.viewport;
    final bool moves = core.navigator.offsetAfter(delta) != viewport.offset;
    if (moves) {
      _register(event, () {
        _pageTurn = 0;
        core.navigator.scrollBy(delta);
      });
      return;
    }
    if (!viewport.horizontal) return;
    // A plain wheel has to work for pages that are side by side, too: down is
    // always towards the end of the document.
    final int direction = viewport.readingDirection;
    final double main = delta.dx != 0 ? delta.dx : delta.dy * direction;
    if (!viewport.layout!.paged) {
      final Offset along = Offset(main, 0);
      if (core.navigator.offsetAfter(along) != viewport.offset) {
        _register(event, () => core.navigator.scrollBy(along));
      }
      return;
    }
    final int turn = main.sign.toInt() * direction;
    if (main == 0 || viewport.layout!.turn(viewport.currentPage, turn) == null) return;
    _register(event, () {
      // The rest of the same swipe must not turn more pages.
      if (core.motion.isActive || (_pageTurnPause?.isActive ?? false)) return;
      if (_pageTurn.sign != main.sign) _pageTurn = 0;
      _pageTurn += main;
      if (_pageTurn.abs() < 40) return;
      _pageTurn = 0;
      core.navigator.turnPage(turn);
      // As long as the slide would take, which is not there to wait for.
      if (!core.motion.isActive) {
        _pageTurnPause = Timer(const Duration(milliseconds: 300), () {});
      }
    });
  }

  /// Tracks the mouse for the [cursor].
  void onHover(PointerHoverEvent event) {
    _hover = event.localPosition;
    _updateCursor();
  }

  /// The mouse left the viewer.
  void onExit(PointerExitEvent event) => _hover = null;

  void _updateCursor() {
    final Offset? position = _hover;
    if (position == null || core.isDisposed) return;
    cursor.value = _cursorAt(position);
  }

  MouseCursor _cursorAt(Offset position) {
    final PagePoint? at = core.viewport.hitTest(position);
    if (at == null) return SystemMouseCursors.basic;
    if (core.options.showScrollIndicators) {
      final ScrollIndicators indicators = ScrollIndicators(core.viewport);
      if (indicators.hitsVertical(position) || indicators.hitsHorizontal(position)) {
        return SystemMouseCursors.basic;
      }
    }
    if (core.links.linkAt(at) != null) return SystemMouseCursors.click;
    if (!core.options.enableTextSelection) return SystemMouseCursors.basic;
    final text = core.content.textOf(at.page);
    if (text == null) {
      // The cursor is updated when the text arrives.
      unawaited(core.content.loadText(at.page));
      return SystemMouseCursors.basic;
    }
    return text.characterAt(at.point) == null ? SystemMouseCursors.basic : SystemMouseCursors.text;
  }

  /// Stops listening.
  void dispose() {
    core.viewport.removeListener(_updateCursor);
    core.content.removeListener(_updateCursor);
    _pageTurnPause?.cancel();
    cursor.dispose();
    menu.dispose();
    menuFocusNode.dispose();
    dragging.dispose();
  }
}
