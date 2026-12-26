import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart' show Axis;

/// Receives what a [ViewerGestureRecognizer] recognizes. Positions are in the
/// viewer's coordinates.
abstract interface class ViewerGestureHandler {
  /// Whether dragging one pointer of this [kind] does anything. If not, the
  /// drag is left to the widgets around the viewer.
  bool canDrag(PointerDeviceKind kind);

  /// Whether a long press does anything.
  bool get canLongPress;

  /// A pointer went down; nothing is decided yet.
  void onPointerDown();

  /// Whether the last pointer went down on a widget of the app, which may want
  /// the tap for itself.
  bool get isOnPageWidget;

  /// Whether a double tap at [position] does anything.
  bool canDoubleTap(Offset position, PointerDeviceKind kind);

  /// A tap ended. Comes right away, before a double tap can be ruled out.
  void onTapUp(Offset position, PointerDeviceKind kind);

  /// A tap was not followed by a second one.
  void onSingleTap();

  /// A second tap followed the first.
  void onDoubleTap(Offset position, PointerDeviceKind kind);

  /// A finger was held still.
  void onLongPressStart(Offset position);

  /// The finger moved after [onLongPressStart].
  void onLongPressMove(Offset position);

  /// The finger was lifted or lost after [onLongPressStart].
  void onLongPressEnd();

  /// A drag or pinch began. [origin] is where the pointer went down.
  void onDragStart(Offset origin, PointerDeviceKind kind);

  /// The pointers moved by [delta] to [position] and spread by [scale].
  void onDragUpdate(Offset position, Offset delta, double scale);

  /// The drag or pinch ended with [velocity], in pixels per second.
  void onDragEnd(Offset velocity);
}

/// Recognizes every gesture of the viewer as one unit.
///
/// Embedders expect `gestureRecognizers` to work as for a platform view: if a
/// recognizer in that set wins, the *whole* view gets the pointer, taps and
/// pinches included. Separate recognizers would instead lose to the winner, so
/// this one is the captain of a team with them, and sorts out the gesture
/// itself.
class ViewerGestureRecognizer extends OneSequenceGestureRecognizer {
  /// Creates a recognizer that claims pointers on behalf of [factories].
  ViewerGestureRecognizer({
    required this.handler,
    Set<Factory<OneSequenceGestureRecognizer>> factories =
        const <Factory<OneSequenceGestureRecognizer>>{},
    super.debugOwner,
  }) : super(allowedButtonsFilter: (int buttons) => buttons == kPrimaryButton) {
    team = GestureArenaTeam()..captain = this;
    _teammates = <OneSequenceGestureRecognizer>[
      for (final Factory<OneSequenceGestureRecognizer> factory in factories)
        _prepare(factory.constructor()..team = team),
    ];
  }

  /// Receives the gestures.
  final ViewerGestureHandler handler;

  /// Where the scrollable around the viewer scrolls, if there is one. It may take
  /// one finger of a pinch.
  Axis? surroundingScrollAxis;

  late final List<OneSequenceGestureRecognizer> _teammates;

  final Map<int, _Pointer> _pointers = <int, _Pointer>{};
  bool _accepted = false;
  bool _moved = false;
  bool _dragging = false;
  bool _longPressing = false;
  bool _multiTouch = false;

  /// Whether to take a drag as soon as it is one, before the widgets around the
  /// viewer can.
  bool _claimsDrag = false;

  /// Whether every pointer is on a widget of the app, which may want the pinch.
  bool _allOnPageWidgets = false;
  Duration _lastPinch = Duration.zero;
  Offset _focal = Offset.zero;
  double _span = 0;
  Timer? _longPressTimer;
  _Tap? _undecidedTap;
  _Tap? _lastTap;
  Timer? _doubleTapTimer;

  /// Some recognizers only compete when they have a callback.
  static OneSequenceGestureRecognizer _prepare(OneSequenceGestureRecognizer recognizer) {
    if (recognizer is LongPressGestureRecognizer) {
      recognizer.onLongPress ??= () {};
    } else if (recognizer is DragGestureRecognizer) {
      recognizer.onDown ??= (_) {};
    } else if (recognizer is TapGestureRecognizer) {
      recognizer.onTapDown ??= (_) {};
    }
    return recognizer;
  }

  @override
  String get debugDescription => 'PDF viewer';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _addPointer(event);
    for (final OneSequenceGestureRecognizer teammate in _teammates) {
      if (teammate is EagerGestureRecognizer && handler.isOnPageWidget) {
        _claimsDrag = true;
      } else {
        teammate.addPointer(event);
      }
    }
  }

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    super.addAllowedPointerPanZoom(event);
    startTrackingPointer(event.pointer, event.transform);
    for (final OneSequenceGestureRecognizer teammate in _teammates) {
      teammate.addPointerPanZoom(event);
    }
    _addPointer(event);
  }

  void _addPointer(PointerEvent event) {
    if (_pointers.isEmpty) {
      _accepted = false;
      _moved = false;
      _multiTouch = false;
      _claimsDrag = false;
      _lastPinch = Duration.zero;
    }
    final bool first = _pointers.isEmpty;
    _pointers[event.pointer] = _Pointer(event.localPosition, event.kind);
    handler.onPointerDown();
    _allOnPageWidgets = handler.isOnPageWidget && (first || _allOnPageWidgets);
    if (_pointers.length > 1) {
      _stopLongPressTimer();
      _multiTouch = true;
      _moved = true;
      _resetReference();
      // Nothing around the viewer handles two fingers.
      if (!_allOnPageWidgets) resolve(GestureDisposition.accepted);
    } else if (event.kind != PointerDeviceKind.mouse && event.kind != PointerDeviceKind.trackpad) {
      _longPressTimer = Timer(kLongPressTimeout, _onLongPressTimeout);
    }
  }

  void _onLongPressTimeout() {
    _longPressTimer = null;
    if (_moved || _pointers.length != 1 || !handler.canLongPress) return;
    _longPressing = true;
    if (_accepted) {
      handler.onLongPressStart(_pointers.values.single.position);
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  void _stopLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  @override
  void handleEvent(PointerEvent event) {
    final _Pointer? pointer = _pointers[event.pointer];
    if (pointer == null) return;
    if (event is PointerMoveEvent || event is PointerPanZoomUpdateEvent) {
      pointer.update(event);
      _onMove(event, pointer);
    } else if (event is PointerUpEvent ||
        event is PointerCancelEvent ||
        event is PointerPanZoomEndEvent) {
      _onEnd(event, pointer);
      stopTrackingPointer(event.pointer);
    }
  }

  void _onMove(PointerEvent event, _Pointer pointer) {
    if (_longPressing) {
      if (_accepted) handler.onLongPressMove(pointer.position);
      return;
    }
    if (_dragging) {
      _updateDrag(event.timeStamp);
      return;
    }
    final double distance = (pointer.position - pointer.origin).distance;
    final bool pinching = _multiTouch || (pointer.scale - 1).abs() > 0.01;
    // A trackpad gesture is never a tap, so it needs no threshold of its own.
    final bool trackpad = pointer.kind == PointerDeviceKind.trackpad;
    if (distance > (trackpad ? 0 : computeHitSlop(pointer.kind, gestureSettings))) {
      _moved = true;
      _stopLongPressTimer();
      if (!_accepted && (_claimsDrag || (_multiTouch && _wouldScrollAround(pointer)))) {
        resolve(GestureDisposition.accepted);
      }
    }
    if (!pinching && (!_moved || !handler.canDrag(pointer.kind))) return;
    final bool claims = pinching
        ? !_allOnPageWidgets || _isLargePinch(pointer)
        // Farther than a scrollable waits: without help from `factories`, the
        // widgets around the viewer come first, as with a platform view.
        : distance > computePanSlop(pointer.kind, gestureSettings);
    if (!_accepted && claims) resolve(GestureDisposition.accepted);
    if (_accepted) _startDrag(pointer, event.timeStamp);
  }

  bool _wouldScrollAround(_Pointer pointer) {
    final Offset moved = pointer.position - pointer.origin;
    final double along = switch (surroundingScrollAxis) {
      Axis.vertical => moved.dy,
      Axis.horizontal => moved.dx,
      null => 0,
    };
    return along.abs() > computeHitSlop(pointer.kind, gestureSettings);
  }

  /// Whether a [ScaleGestureRecognizer] would take the pinch by now. One on a
  /// page is asked first, so it wins.
  bool _isLargePinch(_Pointer pointer) {
    if (pointer.kind == PointerDeviceKind.trackpad) return (pointer.scale - 1).abs() > 0.05;
    final Offset center = _center();
    return (_spread(center) - _span).abs() > computeScaleSlop(pointer.kind) ||
        (center - _focal).distance > computePanSlop(pointer.kind, gestureSettings);
  }

  void _startDrag(_Pointer pointer, Duration time) {
    _dragging = true;
    _resetReference();
    handler.onDragStart(pointer.origin, pointer.kind);
    if (!_multiTouch && pointer.kind != PointerDeviceKind.touch) {
      // A finger covers where it started, but a mouse visibly has to stay on
      // what it grabbed.
      _focal = pointer.origin;
      _span = 1;
      _updateDrag(time);
    }
  }

  Offset _center() {
    Offset sum = Offset.zero;
    for (final _Pointer pointer in _pointers.values) {
      sum += pointer.position;
    }
    return sum / _pointers.length.toDouble();
  }

  double _spread(Offset center) {
    if (_pointers.length < 2) return _pointers.values.firstOrNull?.scale ?? 1;
    double sum = 0;
    for (final _Pointer pointer in _pointers.values) {
      sum += (pointer.position - center).distance;
    }
    return math.max(1, sum / _pointers.length);
  }

  void _resetReference() {
    _focal = _center();
    _span = _spread(_focal);
  }

  void _updateDrag(Duration time) {
    final Offset center = _center();
    final double span = _spread(center);
    final double scale = span / _span;
    if (_pointers.length > 1 || scale != 1) _lastPinch = time;
    final Offset delta = center - _focal;
    _focal = center;
    _span = span;
    // Pan-zoom events keep the cursor where it is; that is where to zoom.
    final _Pointer first = _pointers.values.first;
    handler.onDragUpdate(
      first.kind == PointerDeviceKind.trackpad ? first.origin : center,
      delta,
      scale,
    );
  }

  void _onEnd(PointerEvent event, _Pointer pointer) {
    _stopLongPressTimer();
    final bool last = _pointers.length == 1;
    if (_longPressing) {
      if (last) _endLongPress();
    } else if (_dragging) {
      if (last) {
        _dragging = false;
        // Fingers rarely leave a pinch at the same time; what the last one does
        // meanwhile is not a fling.
        final bool afterPinch =
            _lastPinch != Duration.zero &&
            event.timeStamp - _lastPinch < const Duration(milliseconds: 100);
        handler.onDragEnd(
          event is PointerCancelEvent || afterPinch
              ? Offset.zero
              : pointer.tracker.getVelocity().clampMagnitude(0, 8000).pixelsPerSecond,
        );
      }
    } else if (!_moved && event is PointerUpEvent) {
      final _Tap tap = _Tap(event.pointer, pointer.position, pointer.kind);
      if (_accepted) {
        _onTap(tap);
      } else {
        // The arena decides after this event.
        _undecidedTap = tap;
      }
    } else if (!_accepted) {
      resolvePointer(event.pointer, GestureDisposition.rejected);
    }
    _pointers.remove(event.pointer);
    if (_pointers.isNotEmpty) _resetReference();
  }

  void _endLongPress() {
    _longPressing = false;
    if (_accepted) handler.onLongPressEnd();
  }

  void _onTap(_Tap tap) {
    final _Tap? previous = _lastTap;
    _doubleTapTimer?.cancel();
    _lastTap = null;
    final bool canDoubleTap = handler.canDoubleTap(tap.position, tap.kind);
    if (canDoubleTap &&
        previous != null &&
        previous.kind == tap.kind &&
        (previous.position - tap.position).distance < kDoubleTapSlop) {
      handler.onDoubleTap(tap.position, tap.kind);
      return;
    }
    if (previous != null) handler.onSingleTap();
    if (!canDoubleTap) {
      handler.onTapUp(tap.position, tap.kind);
      handler.onSingleTap();
      return;
    }
    _lastTap = tap;
    _doubleTapTimer = Timer(kDoubleTapTimeout, () {
      _lastTap = null;
      handler.onSingleTap();
    });
    handler.onTapUp(tap.position, tap.kind);
  }

  @override
  void acceptGesture(int pointer) {
    _accepted = true;
    final _Tap? tap = _undecidedTap;
    if (tap != null && tap.pointer == pointer) {
      _undecidedTap = null;
      _onTap(tap);
    } else if (_longPressing && _pointers.length == 1) {
      handler.onLongPressStart(_pointers.values.single.position);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (_undecidedTap?.pointer == pointer) _undecidedTap = null;
    if (_pointers.remove(pointer) != null) {
      _stopLongPressTimer();
      if (_pointers.isEmpty) {
        if (_longPressing) _endLongPress();
        if (_dragging) {
          _dragging = false;
          handler.onDragEnd(Offset.zero);
        }
      } else {
        _resetReference();
      }
    }
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _stopLongPressTimer();
    _doubleTapTimer?.cancel();
    for (final OneSequenceGestureRecognizer teammate in _teammates) {
      teammate.dispose();
    }
    super.dispose();
  }
}

class _Pointer {
  _Pointer(this.origin, this.kind) : position = origin, tracker = VelocityTracker.withKind(kind);

  final Offset origin;
  final PointerDeviceKind kind;
  final VelocityTracker tracker;
  Offset position;

  /// The scale a trackpad reports.
  double scale = 1;

  void update(PointerEvent event) {
    if (event is PointerPanZoomUpdateEvent) {
      position = origin + event.localPan;
      scale = event.scale;
    } else {
      position = event.localPosition;
    }
    tracker.addPosition(event.timeStamp, position);
  }
}

class _Tap {
  const _Tap(this.pointer, this.position, this.kind);

  final int pointer;
  final Offset position;
  final PointerDeviceKind kind;
}
