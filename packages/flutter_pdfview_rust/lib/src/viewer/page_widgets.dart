import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import 'viewer_core.dart';
import 'viewport_model.dart';
import 'viewport_navigator.dart';

/// The app's widgets on the pages on or near the screen.
///
/// Builds again only when other pages come near or the app gives a new
/// builder. In between, the widgets follow the pages during layout, in the
/// frame that moves them.
class PageWidgets extends StatefulWidget {
  /// Shows the widgets of [core]'s builder. [onPointerDown] learns of a pointer
  /// that goes down on one of them, before the viewer does.
  const PageWidgets({super.key, required this.core, required this.onPointerDown});

  /// The viewer.
  final ViewerCore core;

  /// Called when a pointer goes down on one of the widgets.
  final PointerDownEventListener onPointerDown;

  @override
  State<PageWidgets> createState() => _PageWidgetsState();
}

class _PageWidgetsState extends State<PageWidgets> {
  ({int first, int last})? _builtPages;

  ViewerCore get _core => widget.core;

  @override
  void initState() {
    super.initState();
    _core.pageWidgetsBuilder.addListener(_rebuild);
    _core.viewport.addListener(_onMoved);
    _core.appearance.addListener(_onMoved);
  }

  @override
  void dispose() {
    _core.pageWidgetsBuilder.removeListener(_rebuild);
    _core.viewport.removeListener(_onMoved);
    _core.appearance.removeListener(_onMoved);
    super.dispose();
  }

  /// The pages within a screen of the visible ones.
  ({int first, int last})? get _nearPages {
    final ViewportModel viewport = _core.viewport;
    if (viewport.layout == null) return null;
    return viewport.visiblePages(viewport.horizontal ? viewport.size.width : viewport.size.height);
  }

  void _onMoved() {
    if (_core.pageWidgetsBuilder.value != null && _nearPages != _builtPages) _rebuild();
  }

  void _rebuild() {
    // A new size moves the pages during layout, too late for this frame.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final PdfPageWidgetsBuilder? builder = _core.pageWidgetsBuilder.value;
    final ({int first, int last})? pages = _builtPages = builder == null ? null : _nearPages;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (builder != null && pages != null)
            for (int page = pages.first; page <= pages.last; page++)
              if (builder(context, page) case final List<PdfPageWidget> widgets
                  when widgets.isNotEmpty)
                Semantics(
                  key: ValueKey<int>(page),
                  container: true,
                  explicitChildNodes: true,
                  // After the text of the page, which has the page number.
                  sortKey: OrdinalSortKey(page + 0.5),
                  // Lets them be read from top to bottom, whatever their order.
                  textDirection: Directionality.of(context),
                  child: _PageWidgetsArea(
                    navigator: _core.navigator,
                    relayout: _core.appearance,
                    page: page,
                    children: <Widget>[
                      for (final (int index, PdfPageWidget placed) in widgets.indexed)
                        _Placed(
                          key: ValueKey<Object>(placed.child.key ?? index),
                          rect: placed.rect,
                          scalesWithPage: placed.scalesWithPage,
                          child: Listener(
                            onPointerDown: widget.onPointerDown,
                            child: RepaintBoundary(child: placed.child),
                          ),
                        ),
                    ],
                  ),
                ),
        ],
      ),
    );
  }
}

class _PlacedParentData extends ContainerBoxParentData<RenderBox> {
  Rect rect = Rect.zero;
  bool scalesWithPage = true;

  /// From the child's coordinates to the area's.
  Matrix4 transform = Matrix4.identity();
}

class _Placed extends ParentDataWidget<_PlacedParentData> {
  const _Placed({
    super.key,
    required this.rect,
    required this.scalesWithPage,
    required super.child,
  });

  final Rect rect;
  final bool scalesWithPage;

  @override
  void applyParentData(RenderObject renderObject) {
    final _PlacedParentData data = renderObject.parentData! as _PlacedParentData;
    if (data.rect == rect && data.scalesWithPage == scalesWithPage) return;
    data
      ..rect = rect
      ..scalesWithPage = scalesWithPage;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _PageWidgetsArea;
}

/// The widgets of one page. Covers the viewer, and places them where their
/// page is now.
class _PageWidgetsArea extends MultiChildRenderObjectWidget {
  const _PageWidgetsArea({
    required this.navigator,
    required this.relayout,
    required this.page,
    super.children,
  });

  final ViewportNavigator navigator;

  /// Notifies when the pages may have moved without the viewport noticing.
  final Listenable relayout;
  final int page;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPageWidgetsArea(navigator: navigator, relayout: relayout, page: page);

  @override
  void updateRenderObject(BuildContext context, _RenderPageWidgetsArea renderObject) =>
      renderObject.page = page;
}

class _RenderPageWidgetsArea extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PlacedParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PlacedParentData> {
  _RenderPageWidgetsArea({required this.navigator, required this.relayout, required this._page});

  final ViewportNavigator navigator;
  final Listenable relayout;

  int get page => _page;
  int _page;
  set page(int value) {
    if (value == _page) return;
    _page = value;
    markNeedsLayout();
  }

  ViewportModel get viewport => navigator.viewport;

  /// Where the page was at the last layout, and its logical pixels per point.
  Offset _origin = Offset.zero;
  double _scale = 1;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PlacedParentData) child.parentData = _PlacedParentData();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    viewport.addListener(markNeedsLayout);
    relayout.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    viewport.removeListener(markNeedsLayout);
    relayout.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final bool placed = viewport.layout != null && page < viewport.layout!.pageCount;
    final Offset origin = _origin = placed ? viewport.pageRect(page).topLeft : Offset.zero;
    final double scale = _scale = placed ? viewport.pageScale(page) : 1;
    for (RenderBox? child = firstChild; child != null; child = childAfter(child)) {
      final _PlacedParentData data = child.parentData! as _PlacedParentData;
      final Rect rect = data.rect;
      final Offset topLeft = origin + rect.topLeft * scale;
      if (data.scalesWithPage) {
        child.layout(BoxConstraints.tight(rect.size));
        data.transform = Matrix4.diagonal3Values(scale, scale, 1)
          ..setTranslationRaw(topLeft.dx, topLeft.dy, 0);
      } else {
        child.layout(BoxConstraints.tight(rect.size * scale));
        data.transform = Matrix4.translationValues(topLeft.dx, topLeft.dy, 0);
      }
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (RenderBox? child = firstChild; child != null; child = childAfter(child)) {
      final RenderBox placed = child;
      final _PlacedParentData data = placed.parentData! as _PlacedParentData;
      context.pushTransform(
        needsCompositing,
        offset,
        data.transform,
        (PaintingContext context, Offset offset) => context.paintChild(placed, offset),
      );
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply((child.parentData! as _PlacedParentData).transform);
  }

  /// Scrolls the document to a text field that gets the keyboard.
  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    if (descendant == null || viewport.layout == null || page >= viewport.layout!.pageCount) {
      super.showOnScreen(descendant: descendant, rect: rect, duration: duration, curve: curve);
      return;
    }
    final Rect shown = MatrixUtils.transformRect(
      descendant.getTransformTo(this),
      rect ?? descendant.paintBounds,
    );
    final Rect onPage = (shown.topLeft - _origin) / _scale & shown.size / _scale;
    final Offset target = viewport.revealOffset(page, onPage);
    final Rect after = viewport.toViewport(page, onPage).shift(viewport.offset - target);
    navigator.reveal(page, onPage, animate: duration > Duration.zero);
    super.showOnScreen(rect: after, duration: duration, curve: curve);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (RenderBox? child = lastChild; child != null; child = childBefore(child)) {
      final RenderBox placed = child;
      final _PlacedParentData data = placed.parentData! as _PlacedParentData;
      final bool hit = result.addWithPaintTransform(
        transform: data.transform,
        position: position,
        hitTest: (BoxHitTestResult result, Offset position) =>
            placed.hitTest(result, position: position),
      );
      if (hit) return true;
    }
    return false;
  }
}
