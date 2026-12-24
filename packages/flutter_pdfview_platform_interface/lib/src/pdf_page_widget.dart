import 'package:flutter/widgets.dart';

/// A widget the viewer shows on a page, such as a form field or a button.
///
/// [rect] is in PDF points from the top left corner of the page as it is
/// shown, with y growing downwards, like the places `onPageTap` reports.
@immutable
class PdfPageWidget {
  /// Places [child] at [rect] on a page.
  const PdfPageWidget({required this.rect, required this.child, this.scalesWithPage = true});

  /// Where the widget is on the page, in PDF points.
  final Rect rect;

  /// The widget. Give it a key to keep its state when the widgets before it on
  /// the same page change.
  final Widget child;

  /// Whether [child] grows and shrinks with the page.
  ///
  /// When `true`, [child] is laid out at the size of [rect] in points, as if a
  /// point were a logical pixel, and scaled with the page. When `false`, it is
  /// laid out at the size [rect] has on the screen, so that its text keeps its
  /// size at every zoom.
  final bool scalesWithPage;
}

/// Signature for the builder of the widgets on page [pageIndex].
typedef PdfPageWidgetsBuilder = List<PdfPageWidget> Function(BuildContext context, int pageIndex);

/// Implemented by a `FlutterPdfViewPlatform` whose viewer shows the widgets of
/// `PdfViewCallbacks.pageWidgetsBuilder` on its pages.
///
/// It is separate from that class, so that implementations written before it
/// keep working: they ignore the builder.
abstract interface class PdfPageWidgetsPlatform {}
