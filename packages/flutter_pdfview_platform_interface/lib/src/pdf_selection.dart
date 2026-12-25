import 'package:flutter/foundation.dart';

import 'pdf_annotation.dart';

/// Text the user selected, and where it is.
@immutable
class PdfSelection {
  /// Creates a selection.
  const PdfSelection({required this.text, required this.areas});

  /// Builds a selection from its method-channel representation [map]: the
  /// `text` and the `areas` as [PdfTextArea.listFrom] reads them.
  ///
  /// Throws a [FormatException] when [map] does not describe one.
  factory PdfSelection.fromMap(Object? map) {
    if (map case {'text': final String text}) {
      return PdfSelection(text: text, areas: PdfTextArea.listFrom(map['areas']));
    }
    throw FormatException('Not a PDF text selection', map);
  }

  /// The selected text.
  final String text;

  /// Where the selected text is, one entry for each page it is on.
  final List<PdfTextArea> areas;

  @override
  bool operator ==(Object other) =>
      other is PdfSelection && other.text == text && listEquals(other.areas, areas);

  @override
  int get hashCode => Object.hash(text, Object.hashAll(areas));

  @override
  String toString() => 'PdfSelection(text: $text, areas: $areas)';
}

/// Signature for the callback that is invoked when the user chooses one of the
/// app's actions in the selection menu: the one the menu showed as [title], at
/// [index] of `PdfViewSettings.selectionActions`. Those may have changed since
/// the menu opened, so compare the title.
typedef SelectionActionCallback = void Function(int index, String title, PdfSelection selection);
