import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../engine/engine.dart';
import 'viewer_core.dart';

/// Exposes the text and links of the visible pages to assistive technology.
///
/// Builds nothing, and loads no text, while none is in use.
class PageSemantics extends StatefulWidget {
  /// Creates semantics for the pages of [core], and puts [child] above them.
  const PageSemantics({
    super.key,
    required this.core,
    required this.textDirection,
    required this.child,
  });

  /// The viewer to describe.
  final ViewerCore core;

  /// The reading direction of the app.
  final TextDirection textDirection;

  /// Shown above the pages. Its semantics are ordered among theirs by
  /// [OrdinalSortKey]: those of a page have its index as key.
  final Widget child;

  @override
  State<PageSemantics> createState() => _PageSemanticsState();
}

class _PageSemanticsState extends State<PageSemantics> {
  late bool _enabled = SemanticsBinding.instance.semanticsEnabled;
  late final Listenable _changes = Listenable.merge(<Listenable>[
    widget.core.viewport,
    widget.core.content,
    widget.core.appearance,
  ]);
  static final Listenable _nothing = Listenable.merge(const <Listenable>[]);

  @override
  void initState() {
    super.initState();
    SemanticsBinding.instance.addSemanticsEnabledListener(_onSemanticsEnabledChanged);
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsEnabledListener(_onSemanticsEnabledChanged);
    super.dispose();
  }

  void _onSemanticsEnabledChanged() =>
      setState(() => _enabled = SemanticsBinding.instance.semanticsEnabled);

  @override
  Widget build(BuildContext context) {
    final ViewerCore core = widget.core;
    return ListenableBuilder(
      listenable: _enabled ? _changes : _nothing,
      builder: (BuildContext context, Widget? child) {
        final bool shown = _enabled && core.viewport.layout != null;
        final ({int first, int last})? pages = shown ? core.viewport.visiblePages() : null;
        final bool canScroll = shown && core.options.enableSwipe;
        final bool horizontal = core.viewport.horizontal;
        final bool mirrored = core.viewport.readingDirection < 0;
        void forward() => _move(1);
        void back() => _move(-1);
        return Semantics(
          container: true,
          explicitChildNodes: true,
          onScrollUp: canScroll && !horizontal ? forward : null,
          onScrollDown: canScroll && !horizontal ? back : null,
          onScrollLeft: canScroll && horizontal ? (mirrored ? back : forward) : null,
          onScrollRight: canScroll && horizontal ? (mirrored ? forward : back) : null,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (pages != null)
                for (int page = pages.first; page <= pages.last; page++) _buildPage(core, page),
              child!,
            ],
          ),
        );
      },
      child: KeyedSubtree(key: const ValueKey<String>('above the pages'), child: widget.child),
    );
  }

  void _move(int direction) {
    final ViewerCore core = widget.core;
    if (core.viewport.horizontal) {
      core.navigator.turnPage(direction);
    } else {
      core.navigator.scrollBy(
        Offset(0, core.viewport.size.height * 0.9 * direction),
        animate: true,
      );
    }
  }

  Widget _buildPage(ViewerCore core, int page) {
    final PdfTextPage? text = core.content.textOf(page);
    if (text == null) unawaited(core.content.loadText(page));
    final double scale = core.viewport.pageScale(page);
    return Positioned.fromRect(
      key: ValueKey<int>(page),
      rect: core.viewport.pageRect(page),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        sortKey: OrdinalSortKey(page.toDouble()),
        label: text?.text.trim() ?? '',
        textDirection: widget.textDirection,
        child: Stack(
          children: <Widget>[
            for (final PdfPageLink link in core.content.linksOf(page) ?? const <PdfPageLink>[])
              Positioned.fromRect(
                rect: link.rect.topLeft * scale & link.rect.size * scale,
                child: Semantics(
                  container: true,
                  link: true,
                  label: link.uri ?? '${(link.pageIndex ?? 0) + 1}',
                  textDirection: widget.textDirection,
                  onTap: () => core.links.follow(link),
                  child: const SizedBox.expand(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
