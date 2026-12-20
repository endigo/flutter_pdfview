import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

/// Shows the outline of a document and returns the entry that was tapped.
Future<PdfOutlineEntry?> showContents(BuildContext context, List<PdfOutlineEntry> outline) {
  return showModalBottomSheet<PdfOutlineEntry>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (BuildContext context) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: ContentsPanel(outline: outline),
    ),
  );
}

/// The entries of an outline, each one indented below its parent.
class ContentsPanel extends StatelessWidget {
  const ContentsPanel({super.key, required this.outline});

  final List<PdfOutlineEntry> outline;

  static Iterable<(PdfOutlineEntry, int)> _flatten(
    List<PdfOutlineEntry> entries, [
    int depth = 0,
  ]) sync* {
    for (final PdfOutlineEntry entry in entries) {
      yield (entry, depth);
      yield* _flatten(entry.children, depth + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<(PdfOutlineEntry, int)> rows = _flatten(outline).toList();
    return ListView.builder(
      shrinkWrap: true,
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int index) {
        final (PdfOutlineEntry entry, int depth) = rows[index];
        final int? page = entry.pageIndex;
        return ListTile(
          contentPadding: EdgeInsetsDirectional.only(start: 24 + 20.0 * depth, end: 24),
          title: Text(entry.title),
          trailing: page != null
              ? Text('${page + 1}')
              : entry.uri != null
              ? const Icon(Icons.open_in_new, size: 18)
              : null,
          // A heading without a page only groups what is below it.
          onTap: page != null ? () => Navigator.pop(context, entry) : null,
        );
      },
    );
  }
}
