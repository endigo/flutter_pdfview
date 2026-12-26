part of '../flutter_pdfview.dart';

/// An action of the app in the menu of selected text, such as "Highlight" or
/// "Define". See [PDFView.selectionActions].
@immutable
class PdfSelectionAction {
  /// Creates an action that shows [title] and calls [onPressed].
  const PdfSelectionAction({required this.title, required this.onPressed});

  /// The text of the menu item.
  final String title;

  /// Invoked with the selected text, and where it is, when the user chooses
  /// the action.
  final void Function(PdfSelection selection) onPressed;
}
