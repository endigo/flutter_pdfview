import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../engine/engine.dart';
import 'page_text.dart';
import 'text_selection.dart';
import 'viewer_core.dart';
import 'viewer_input.dart';

/// The handles and the menu of a selection made by touch, and the menu of a
/// right click. Covers the viewer and lets everything else through.
class SelectionControls extends StatefulWidget {
  /// Creates the controls of the viewer that [core] and [input] belong to.
  const SelectionControls({required this.core, required this.input, super.key});

  /// The viewer.
  final ViewerCore core;

  /// Where dragging a handle goes to.
  final ViewerInput input;

  @override
  State<SelectionControls> createState() => _SelectionControlsState();
}

class _SelectionControlsState extends State<SelectionControls> {
  late final Listenable _changes = Listenable.merge(<Listenable>[
    _core.repaint,
    _core.text.touch,
    _input.menu,
    _input.dragging,
  ]);
  bool _shown = false;

  ViewerCore get _core => widget.core;
  ViewerInput get _input => widget.input;

  bool get _hasHandles => _core.text.touch.value && !_core.text.selection.isEmpty;

  bool get _active => _core.viewport.layout != null && (_hasHandles || _input.menu.value != null);

  @override
  void initState() {
    super.initState();
    _changes.addListener(_onChange);
  }

  @override
  void dispose() {
    _changes.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!_active && !_shown) return;
    // A new size moves the pages during layout, too late for this frame.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      _rebuildAfterFrame();
    } else {
      setState(() {});
    }
  }

  void _rebuildAfterFrame() => SchedulerBinding.instance.addPostFrameCallback((_) {
    if (mounted) setState(() {});
  });

  @override
  Widget build(BuildContext context) {
    _shown = _active;
    if (!_shown) return const SizedBox.shrink();
    // The menu comes back when a fling ends, which nothing else reports.
    if (_core.motion.isActive) _rebuildAfterFrame();
    final Offset? rightClick = _input.menu.value;
    final Rect? selected = _hasHandles && !_input.dragging.value && !_core.motion.isActive
        ? _visibleSelection()
        : null;
    return Stack(
      alignment: Alignment.topLeft,
      children: <Widget>[
        if (_hasHandles)
          for (final bool start in const <bool>[true, false])
            _Handle(
              key: ValueKey<bool>(start),
              start: start,
              line: _handleLine(start: start),
              input: _input,
              toViewer: (Offset global) =>
                  (this.context.findRenderObject()! as RenderBox).globalToLocal(global),
            ),
        if (rightClick != null)
          _menuAt(rightClick & Size.zero, touch: false)
        else if (selected != null)
          _menuAt(selected, touch: true),
      ],
    );
  }

  /// Where the text at one end of the selection is, if that is on screen.
  ({Offset top, Offset bottom})? _handleLine({required bool start}) {
    final TextSelectionModel selection = _core.text.selection;
    final PagePosition position = start ? selection.start : selection.end;
    final ({Offset top, Offset bottom})? line = _core.content
        .textOf(position.page)
        ?.caretLine(position.offset, atStart: start);
    if (line == null) return null;
    final Rect shown = _core.viewport.toViewport(
      position.page,
      Rect.fromPoints(line.top, line.bottom),
    );
    final Size size = _core.viewport.size;
    final bool visible =
        shown.left >= -1 &&
        shown.left <= size.width + 1 &&
        shown.bottom > 0 &&
        shown.top < size.height;
    return visible ? (top: shown.topLeft, bottom: shown.bottomLeft) : null;
  }

  /// The part of the selection that is on screen.
  Rect? _visibleSelection() {
    final Rect view = Offset.zero & _core.viewport.size;
    final ({int first, int last}) pages = _core.viewport.visiblePages();
    Rect? bounds;
    for (int page = pages.first; page <= pages.last; page++) {
      final PdfPageText? text = _core.content.textOf(page);
      if (text == null) continue;
      final ({int start, int end})? range = _core.text.selection.rangeOn(page, text.text.length);
      if (range == null) continue;
      for (final Rect line in text.lineRects(range.start, range.end)) {
        final Rect shown = _core.viewport.toViewport(page, line);
        if (!shown.overlaps(view)) continue;
        bounds = bounds?.expandToInclude(shown.intersect(view)) ?? shown.intersect(view);
      }
    }
    return bounds;
  }

  Widget _menuAt(Rect anchor, {required bool touch}) {
    final WidgetsLocalizations labels =
        Localizations.of<WidgetsLocalizations>(context, WidgetsLocalizations) ??
        const DefaultWidgetsLocalizations();
    void close() => _input.menu.value = null;
    return Positioned.fill(
      child: CustomSingleChildLayout(
        delegate: _MenuLayout(anchor, touch: touch),
        child: _Menu(
          touch: touch,
          items: <(String, VoidCallback)>[
            if (_core.options.enableCopy && !_core.text.selection.isEmpty)
              (
                labels.copyButtonLabel,
                () {
                  close();
                  _core.text.copySelection(clear: touch);
                },
              ),
            (
              labels.selectAllButtonLabel,
              () {
                close();
                _core.text.selectAll(byTouch: touch);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// One of the two grips that resize a selection.
class _Handle extends StatefulWidget {
  const _Handle({
    required this.start,
    required this.line,
    required this.input,
    required this.toViewer,
    super.key,
  });

  final bool start;

  /// The edge of the text it belongs to, or null while that is out of sight.
  final ({Offset top, Offset bottom})? line;
  final ViewerInput input;
  final Offset Function(Offset global) toViewer;

  /// The diameter of the grip, and how far around it a finger may land.
  static const double _size = 22;
  static const double _margin = 13;

  @override
  State<_Handle> createState() => _HandleState();
}

class _HandleState extends State<_Handle> {
  int? _pointer;

  /// From the finger to the middle of the line, which the finger must not hide.
  Offset _grip = Offset.zero;

  void _onDown(PointerDownEvent event) {
    final ({Offset top, Offset bottom})? line = widget.line;
    if (_pointer != null || line == null) return;
    _pointer = event.pointer;
    _grip = Offset.lerp(line.top, line.bottom, 0.5)! - widget.toViewer(event.position);
    widget.input.onHandleDown(start: widget.start);
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    widget.input.onHandleMove(widget.toViewer(event.position) + _grip);
  }

  void _onEnd(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    widget.input.onHandleUp();
  }

  @override
  void dispose() {
    if (_pointer != null) {
      final ViewerInput input = widget.input;
      // Not now: whoever listens cannot rebuild while widgets are removed.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!input.core.isDisposed) input.onHandleUp();
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Offset point = widget.line?.bottom ?? Offset.zero;
    final bool hidden = widget.line == null;
    return Positioned(
      left: point.dx - _Handle._margin - (widget.start ? _Handle._size : 0),
      top: point.dy,
      width: _Handle._size + 2 * _Handle._margin,
      height: _Handle._size + 2 * _Handle._margin,
      // Stays in the tree while hidden, so that a drag can go on.
      child: IgnorePointer(
        ignoring: hidden,
        child: Listener(
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onEnd,
          onPointerCancel: _onEnd,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            gestures: <Type, GestureRecognizerFactory>{
              // Keeps scrollables around the viewer from taking the drag.
              EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                EagerGestureRecognizer.new,
                (_) {},
              ),
            },
            child: hidden ? null : CustomPaint(painter: _HandlePainter(start: widget.start)),
          ),
        ),
      ),
    );
  }
}

class _HandlePainter extends CustomPainter {
  const _HandlePainter({required this.start});

  final bool start;

  @override
  void paint(Canvas canvas, Size size) {
    const Radius round = Radius.circular(_Handle._size / 2);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        const Offset(_Handle._margin, 0) & const Size.square(_Handle._size),
        // The square corner points at the text.
        topLeft: start ? round : Radius.zero,
        topRight: start ? Radius.zero : round,
        bottomLeft: round,
        bottomRight: round,
      ),
      Paint()..color = const Color(0xFF3390FF),
    );
  }

  @override
  bool shouldRepaint(_HandlePainter oldDelegate) => oldDelegate.start != start;
}

/// Puts the menu above the text, or below it where there is no room, and the
/// one of a right click at the mouse.
class _MenuLayout extends SingleChildLayoutDelegate {
  const _MenuLayout(this.anchor, {required this.touch});

  final Rect anchor;
  final bool touch;

  static const double _gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double x = anchor.left;
    double y = anchor.top;
    if (touch) {
      x = anchor.center.dx - childSize.width / 2;
      y = anchor.top - childSize.height - _gap;
      if (y < 0) y = anchor.bottom + _Handle._size + _gap;
    }
    return Offset(
      x.clamp(0, math.max(0, size.width - childSize.width)),
      y.clamp(0, math.max(0, size.height - childSize.height)),
    );
  }

  @override
  bool shouldRelayout(_MenuLayout oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.touch != touch;
}

/// Plain widgets rather than Material ones, which an app may not use at all.
class _Menu extends StatelessWidget {
  const _Menu({required this.items, required this.touch});

  final List<(String, VoidCallback)> items;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final bool dark = MediaQuery.maybePlatformBrightnessOf(context) == Brightness.dark;
    final List<Widget> buttons = <Widget>[
      for (final (String label, VoidCallback onTap) in items)
        _MenuButton(label: label, onTap: onTap, touch: touch, dark: dark),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF303033) : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(touch ? 22 : 6),
        boxShadow: const <BoxShadow>[
          BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: Padding(
        padding: touch
            ? const EdgeInsets.symmetric(horizontal: 4)
            : const EdgeInsets.symmetric(vertical: 4),
        child: touch
            ? Row(mainAxisSize: MainAxisSize.min, children: buttons)
            : IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: buttons,
                ),
              ),
      ),
    );
  }
}

class _MenuButton extends StatefulWidget {
  const _MenuButton({
    required this.label,
    required this.onTap,
    required this.touch,
    required this.dark,
  });

  final String label;
  final VoidCallback onTap;
  final bool touch;
  final bool dark;

  @override
  State<_MenuButton> createState() => _MenuButtonState();
}

class _MenuButtonState extends State<_MenuButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bool touch = widget.touch;
    return Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: ColoredBox(
            color: _hovered && !touch ? const Color(0x263390FF) : const Color(0x00000000),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: touch ? 44 : 28, minWidth: touch ? 44 : 140),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Align(
                  alignment: touch ? Alignment.center : AlignmentDirectional.centerStart,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    style: TextStyle(
                      color: widget.dark ? const Color(0xFFF2F2F2) : const Color(0xFF1C1C1E),
                      fontSize: touch ? 15 : 13,
                      fontWeight: FontWeight.w400,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
