import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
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
  /// Has the focus while one of the menu's buttons has it.
  final FocusNode _menuFocus = FocusNode(debugLabel: 'PDF selection menu');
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
    _menuFocus.dispose();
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
    final Offset? rightClick = _input.menu.value;
    final Rect? selected = _hasHandles && !_input.dragging.value && !_core.motion.isActive
        ? _visibleSelection()
        : null;
    // The keyboard goes back to the viewer when the menu that had it closes.
    if (rightClick == null && selected == null && _menuFocus.hasFocus) {
      _input.focusNode.requestFocus();
    }
    if (!_shown) return const SizedBox.shrink();
    // The menu comes back when a fling ends, which nothing else reports.
    if (_core.motion.isActive) _rebuildAfterFrame();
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
      final PdfTextPage? text = _core.content.textOf(page);
      if (text == null) continue;
      final ({int start, int end})? range = _core.text.selection.rangeOn(page, text.text.length);
      if (range == null) continue;
      for (final Rect line in text.rectsOf(range.start, range.end)) {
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
    final bool hasSelection = !_core.text.selection.isEmpty;
    final List<_MenuItem> items = <_MenuItem>[
      if (_core.options.enableCopy && hasSelection)
        (
          label: labels.copyButtonLabel,
          onPressed: () {
            close();
            _core.text.copySelection(clear: touch);
          },
        ),
      (
        label: labels.selectAllButtonLabel,
        onPressed: () {
          close();
          _core.text.selectAll(byTouch: touch);
        },
      ),
      if (hasSelection)
        for (final (int index, String title) in _core.options.selectionActions.indexed)
          (
            label: title,
            onPressed: () {
              close();
              unawaited(_core.reportSelectionAction(index, title, clear: touch));
            },
          ),
    ];
    return Positioned.fill(
      child: CustomSingleChildLayout(
        delegate: _MenuLayout(anchor, touch: touch),
        child: Focus(
          focusNode: _menuFocus,
          canRequestFocus: false,
          skipTraversal: true,
          child: _MenuKeys(
            onDismiss: touch ? _core.text.clearSelection : close,
            child: touch ? _TouchMenu(items: items, group: _menuFocus) : _ContextMenu(items: items),
          ),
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
/// one of a right click at the mouse. Keeps it inside the viewer.
class _MenuLayout extends SingleChildLayoutDelegate {
  const _MenuLayout(this.anchor, {required this.touch});

  final Rect anchor;
  final bool touch;

  static const double _gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(const EdgeInsets.all(_gap));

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
      x.clamp(_gap, math.max(_gap, size.width - childSize.width - _gap)),
      y.clamp(_gap, math.max(_gap, size.height - childSize.height - _gap)),
    );
  }

  @override
  bool shouldRelayout(_MenuLayout oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.touch != touch;
}

typedef _MenuItem = ({String label, VoidCallback onPressed});

/// Moves between the buttons of a menu with the arrow keys, and closes it with
/// escape, also in an app without the shortcuts of a `WidgetsApp`.
class _MenuKeys extends StatelessWidget {
  const _MenuKeys({required this.onDismiss, required this.child});

  final VoidCallback onDismiss;
  final Widget child;

  static const Map<ShortcutActivator, Intent> _keys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(TraversalDirection.up),
    SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(TraversalDirection.down),
    SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(TraversalDirection.left),
    SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(
      TraversalDirection.right,
    ),
    SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
  };

  @override
  Widget build(BuildContext context) => Actions(
    actions: <Type, Action<Intent>>{
      DirectionalFocusIntent: DirectionalFocusAction(),
      DismissIntent: CallbackAction<DismissIntent>(onInvoke: (_) => onDismiss()),
    },
    child: Shortcuts(
      shortcuts: _keys,
      child: FocusTraversalGroup(child: child),
    ),
  );
}

/// The look of a menu, in plain widgets rather than Material ones, which an
/// app may not use at all.
class _MenuStyle {
  _MenuStyle.of(BuildContext context, {required this.touch})
    : dark = MediaQuery.maybePlatformBrightnessOf(context) == Brightness.dark,
      textScaler = MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling,
      textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr,
      _inherited = DefaultTextStyle.of(context).style;

  final bool touch;
  final bool dark;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final TextStyle _inherited;

  /// Room beside the label of a button.
  static const double padding = 14;

  double get minHeight => touch ? 44 : 28;

  double get minWidth => touch ? 44 : 140;

  Color get background => dark ? const Color(0xFF303033) : const Color(0xFFFFFFFF);

  Color get highlight => const Color(0x263390FF);

  TextStyle get text => _inherited.merge(
    TextStyle(
      color: dark ? const Color(0xFFF2F2F2) : const Color(0xFF1C1C1E),
      fontSize: touch ? 15 : 13,
      fontWeight: FontWeight.w400,
      decoration: TextDecoration.none,
    ),
  );

  /// The width of a button that shows [label] on one line.
  double buttonWidth(String label) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: label, style: text),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final double width = painter.width.ceilToDouble() + 2 * padding;
    painter.dispose();
    return math.max(minWidth, width);
  }

  Widget frame({required Widget child}) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(touch ? 22 : 6),
      boxShadow: const <BoxShadow>[
        BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 2)),
      ],
    ),
    child: ClipRRect(borderRadius: BorderRadius.circular(touch ? 22 : 6), child: child),
  );
}

/// The menu of a selection made by touch: one row, and the buttons that do not
/// fit behind a button that shows them in a list.
class _TouchMenu extends StatefulWidget {
  const _TouchMenu({required this.items, required this.group});

  final List<_MenuItem> items;

  /// Has the focus while a button of the menu has it.
  final FocusNode group;

  @override
  State<_TouchMenu> createState() => _TouchMenuState();
}

class _TouchMenuState extends State<_TouchMenu> {
  bool _showsList = false;

  /// Whether the first button of what is shown takes the focus, as after the
  /// keyboard pressed the button that switched.
  bool _focusFirst = false;

  void _switch() => setState(() {
    _focusFirst = widget.group.hasFocus;
    _showsList = !_showsList;
  });

  @override
  Widget build(BuildContext context) {
    final _MenuStyle style = _MenuStyle.of(context, touch: true);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double edge = 4;
        final double room = constraints.maxWidth - 2 * edge;
        final double more = style.minWidth;
        final List<double> widths = <double>[
          for (final _MenuItem item in widget.items)
            math.min(style.buttonWidth(item.label), math.max(style.minWidth, room - more)),
        ];
        int fitting = widths.length;
        if (widths.fold(0.0, (double sum, double width) => sum + width) > room) {
          double used = more;
          fitting = 0;
          while (fitting < widths.length && used + widths[fitting] <= room) {
            used += widths[fitting++];
          }
        }
        final List<_MenuItem> rest = widget.items.sublist(fitting);
        final Widget content = _showsList && rest.isNotEmpty
            ? IntrinsicWidth(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _MenuButton(
                        label: '‹',
                        semanticsLabel: 'Back',
                        onPressed: _switch,
                        style: style,
                        autofocus: _focusFirst,
                      ),
                      for (final _MenuItem item in rest)
                        _MenuButton(
                          label: item.label,
                          onPressed: item.onPressed,
                          style: style,
                          maxLines: 3,
                        ),
                    ],
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: edge),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (int index = 0; index < fitting; index++)
                      SizedBox(
                        width: widths[index],
                        child: _MenuButton(
                          label: widget.items[index].label,
                          onPressed: widget.items[index].onPressed,
                          style: style,
                          autofocus: _focusFirst && index == 0,
                        ),
                      ),
                    if (rest.isNotEmpty)
                      SizedBox(
                        width: more,
                        child: _MenuButton(
                          label: '⋯',
                          semanticsLabel: 'More',
                          onPressed: _switch,
                          style: style,
                          autofocus: _focusFirst && fitting == 0,
                        ),
                      ),
                  ],
                ),
              );
        return style.frame(child: content);
      },
    );
  }
}

/// The menu of a right click: a list that scrolls when it is longer than the
/// viewer.
class _ContextMenu extends StatelessWidget {
  const _ContextMenu({required this.items});

  final List<_MenuItem> items;

  static const double _maxWidth = 280;

  @override
  Widget build(BuildContext context) {
    final _MenuStyle style = _MenuStyle.of(context, touch: false);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: style.frame(
        child: IntrinsicWidth(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (final (int index, _MenuItem item) in items.indexed)
                  _MenuButton(
                    label: item.label,
                    onPressed: item.onPressed,
                    style: style,
                    maxLines: 2,
                    // As in the menus of desktops, the arrow keys work at once.
                    autofocus: index == 0,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuButton extends StatefulWidget {
  const _MenuButton({
    required this.label,
    required this.onPressed,
    required this.style,
    this.semanticsLabel,
    this.maxLines = 1,
    this.autofocus = false,
  });

  final String label;

  /// Read out instead of [label], which is a symbol.
  final String? semanticsLabel;
  final VoidCallback onPressed;
  final _MenuStyle style;
  final int maxLines;
  final bool autofocus;

  @override
  State<_MenuButton> createState() => _MenuButtonState();
}

class _MenuButtonState extends State<_MenuButton> {
  final FocusNode _focus = FocusNode(debugLabel: 'PDF selection menu button');
  bool _hovered = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    // Not `autofocus`, which leaves the focus where it is: in the viewer.
    if (widget.autofocus) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  static const Map<ShortcutActivator, Intent> _keys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
  };

  @override
  Widget build(BuildContext context) {
    final _MenuStyle style = widget.style;
    final bool touch = style.touch;
    return Semantics(
      button: true,
      onTap: widget.onPressed,
      label: widget.semanticsLabel,
      excludeSemantics: widget.semanticsLabel != null,
      child: FocusableActionDetector(
        focusNode: _focus,
        mouseCursor: SystemMouseCursors.basic,
        shortcuts: _keys,
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed()),
        },
        onShowHoverHighlight: (bool hovered) => setState(() => _hovered = hovered && !touch),
        onShowFocusHighlight: (bool focused) => setState(() => _focused = focused),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onPressed,
          child: ColoredBox(
            color: _hovered || _focused ? style.highlight : const Color(0x00000000),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: style.minHeight, minWidth: style.minWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _MenuStyle.padding, vertical: 4),
                child: Align(
                  alignment: touch && widget.maxLines == 1
                      ? Alignment.center
                      : AlignmentDirectional.centerStart,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    widget.label,
                    maxLines: widget.maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: style.text,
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
