part of '../flutter_pdfview.dart';

/// A Material slider for [PDFView] that previews a page and jumps on release.
/// Typically placed inside a Material surface below the viewer.
class PdfPageScrubber extends StatefulWidget {
  /// [page] and [onPageSelected] use zero-based indexes.
  const PdfPageScrubber({
    super.key,
    required this.page,
    required this.pageCount,
    required this.onPageSelected,
    this.labelBuilder,
  });

  /// The currently visible page.
  final int page;

  /// The total number of pages. With zero or one page the control is disabled.
  final int pageCount;

  /// Called once at the end of the drag.
  final ValueChanged<int> onPageSelected;

  /// Optional localized preview and accessibility label for a zero-based index.
  final String Function(int index, int count)? labelBuilder;

  @override
  State<PdfPageScrubber> createState() => _PdfPageScrubberState();
}

class _PdfPageScrubberState extends State<PdfPageScrubber> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final int count = widget.pageCount;
    final bool enabled = count > 1;
    final double value = enabled ? (_drag ?? widget.page.toDouble()).clamp(0.0, count - 1.0) : 0;
    String label(double v) =>
        widget.labelBuilder?.call(v.round(), count) ?? '${count <= 0 ? 0 : v.round() + 1} / $count';
    return Slider(
      value: value,
      max: enabled ? count - 1.0 : 1,
      divisions: enabled ? count - 1 : null,
      label: label(value),
      semanticFormatterCallback: label,
      onChanged: enabled ? (double value) => setState(() => _drag = value) : null,
      onChangeEnd: enabled
          ? (double value) {
              setState(() => _drag = null);
              widget.onPageSelected(value.round());
            }
          : null,
    );
  }
}

/// A Material menu of zoom factors relative to a reference scale.
///
/// A fitted page has scale 1, except with PDFKit on iOS, where rotating or
/// resizing the view changes its scale. There, multiply the chosen factor by
/// [PDFViewController.getFitScale] when it is chosen, rather than passing a
/// [baseScale] read earlier:
///
/// ```dart
/// PdfZoomPresets(
///   onSelected: (factor) async =>
///       controller.setScale(factor * await controller.getFitScale()),
/// )
/// ```
class PdfZoomPresets extends StatelessWidget {
  /// Sends the chosen absolute scale to [onSelected].
  const PdfZoomPresets({
    super.key,
    required this.onSelected,
    this.baseScale = 1,
    this.factors = const <double>[1, 1.5, 2, 3, 4],
    this.tooltip,
  }) : assert(baseScale > 0);

  /// For example, pass [PDFViewController.setScale].
  final ValueChanged<double> onSelected;

  /// The scale corresponding to 100%.
  final double baseScale;

  /// Zoom factors to show as percentages.
  final List<double> factors;

  /// Localized label for the menu button.
  final String? tooltip;

  @override
  Widget build(BuildContext context) => PopupMenuButton<double>(
    tooltip: tooltip,
    icon: const Icon(Icons.zoom_in_map),
    onSelected: (double factor) => onSelected(factor * baseScale),
    itemBuilder: (BuildContext context) => <PopupMenuEntry<double>>[
      for (final double factor in factors)
        PopupMenuItem<double>(value: factor, child: Text('${(factor * 100).round()}%')),
    ],
  );
}
