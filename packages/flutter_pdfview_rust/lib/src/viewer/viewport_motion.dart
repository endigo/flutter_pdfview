import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'viewport_model.dart';

/// Moves a viewport over time. Starting one motion ends the previous one.
class ViewportMotion {
  /// Creates motions for [viewport] that tick with [vsync].
  ViewportMotion(TickerProvider vsync, this.viewport) {
    _ticker = vsync.createTicker(_tick);
  }

  /// What moves.
  final ViewportModel viewport;

  late final Ticker _ticker;

  /// Advances the motion to a time in seconds; returns whether it is over.
  bool Function(double seconds)? _step;
  VoidCallback? _onEnd;

  /// Where a motion between two scroll offsets leads in another layout.
  ({Offset? Function()? target, int? page})? _elsewhere;

  /// What a zoom leads to while it is on its way there.
  ViewportModel? get destination => _destination;
  ViewportModel? _destination;

  /// Called when a zoom has a new [destination] and when it has arrived, but not
  /// when it is stopped.
  VoidCallback? onDestinationChanged;

  void Function()? _startZoomHere;

  /// Whether something is moving.
  bool get isActive => _ticker.isActive;

  /// Ends the motion where it is, without its completion callback.
  void stop() {
    _step = null;
    _onEnd = null;
    _elsewhere = null;
    _destination = null;
    _startZoomHere = null;
    if (_ticker.isActive) _ticker.stop();
  }

  void _start(bool Function(double seconds) step, [VoidCallback? onEnd]) {
    stop();
    _step = step;
    _onEnd = onEnd;
    _ticker.start();
  }

  /// Ends a motion between two scroll offsets, which mean nothing in a new layout,
  /// and goes to where it was heading at once. A zoom goes on from where it is.
  /// Runs while the widget tree is being laid out.
  void layoutChanged() {
    _startZoomHere?.call();
    final ({Offset? Function()? target, int? page})? elsewhere = _elsewhere;
    if (elsewhere == null) return;
    stop();
    final Offset? target = elsewhere.target?.call();
    if (target != null) viewport.scrollTo(target, page: elsewhere.page, notify: false);
  }

  void _tick(Duration elapsed) {
    if (!(_step?.call(elapsed.inMicroseconds / Duration.microsecondsPerSecond) ?? true)) return;
    final VoidCallback? onEnd = _onEnd;
    stop();
    onEnd?.call();
  }

  /// Scrolls to [target]. [page] names the page a jump is aimed at.
  ///
  /// If the layout changes on the way, [again] tells the target in the new one.
  /// Without it, the motion ends.
  void scrollTo(
    Offset target, {
    int? page,
    Offset? Function()? again,
    Duration duration = const Duration(milliseconds: 300),
  }) {
    final Offset from = viewport.offset;
    final double length = duration.inMicroseconds / Duration.microsecondsPerSecond;
    _start((double seconds) {
      final double t = math.min(1, seconds / length);
      if (t < 1) {
        viewport.scrollTo(
          Offset.lerp(from, target, Curves.easeOutCubic.transform(t))!,
          page: page,
          arrived: false,
        );
        return false;
      }
      viewport.scrollTo(target, page: page);
      return true;
    });
    _elsewhere = (target: again, page: page);
  }

  /// Zooms to [target] around [focal].
  void zoomTo(
    double target,
    Offset focal, {
    Duration duration = const Duration(milliseconds: 200),
  }) {
    final double from = viewport.zoom;
    late ViewportPlace start;
    final double length = duration.inMicroseconds / Duration.microsecondsPerSecond;
    _start((double seconds) {
      final double t = math.min(1, seconds / length);
      // Equal ratios look like a steady zoom, equal differences do not.
      final double zoom = from * math.pow(target / from, Curves.easeInOut.transform(t)).toDouble();
      viewport.zoomTo(t < 1 ? zoom : target, focal, from: start);
      return t >= 1;
    }, () => onDestinationChanged?.call());
    void startHere() {
      start = viewport.place;
      _destination = viewport.zoomed(target, focal);
    }

    startHere();
    _startZoomHere = startHere;
    onDestinationChanged?.call();
  }

  /// Continues a drag that ended with [velocity], between [min] and [max].
  ///
  /// See [scrollTo] for [again].
  void coast(
    Offset velocity, {
    required Offset min,
    required Offset max,
    VoidCallback? onEnd,
    Offset? Function()? again,
  }) {
    const double drag = 0.135;
    const Tolerance tolerance = Tolerance(velocity: 15, distance: 0.5);
    final FrictionSimulation x = FrictionSimulation(
      drag,
      viewport.offset.dx,
      velocity.dx,
      tolerance: tolerance,
    );
    final FrictionSimulation y = FrictionSimulation(
      drag,
      viewport.offset.dy,
      velocity.dy,
      tolerance: tolerance,
    );
    _start((double seconds) {
      final Offset target = Offset(
        x.x(seconds).clamp(min.dx, max.dx),
        y.x(seconds).clamp(min.dy, max.dy),
      );
      viewport.scrollTo(target);
      final bool xDone = x.isDone(seconds) || target.dx != x.x(seconds);
      final bool yDone = y.isDone(seconds) || target.dy != y.x(seconds);
      return xDone && yDone;
    }, onEnd);
    _elsewhere = (target: again, page: null);
  }

  /// Scrolls by [velocity] per second until it is zero, calling [onScroll]
  /// after every step. Used while a selection is dragged past an edge.
  void autoScroll(Offset Function() velocity, VoidCallback onScroll) {
    double last = 0;
    _start((double seconds) {
      final Offset current = velocity();
      if (current == Offset.zero) return true;
      viewport.scrollTo(viewport.offset + current * (seconds - last));
      last = seconds;
      onScroll();
      return false;
    });
  }

  /// Releases the ticker.
  void dispose() {
    stop();
    _ticker.dispose();
  }
}
