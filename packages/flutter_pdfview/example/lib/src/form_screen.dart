import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_documents.dart';

/// Widgets of the app on a page, as a form, and an action of the app for
/// selected text.
class FormScreen extends StatefulWidget {
  const FormScreen({super.key});

  @override
  State<FormScreen> createState() => _FormScreenState();
}

class _FormScreenState extends State<FormScreen> {
  /// Places on the first page, in PDF points. The page is 612 points wide.
  static const Rect _nameField = Rect.fromLTWH(72, 140, 300, 56);
  static const Rect _signButton = Rect.fromLTWH(392, 144, 148, 48);

  final TextEditingController _name = TextEditingController();
  List<PdfAnnotation> _highlights = const <PdfAnnotation>[];
  int _nextId = 0;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _sign() {
    final String name = _name.text.trim();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(name.isEmpty ? 'Type your name first' : 'Signed by $name')),
      );
  }

  void _highlight(PdfSelection selection) {
    setState(() {
      _highlights = <PdfAnnotation>[
        ..._highlights,
        for (final PdfTextArea area in selection.areas)
          PdfHighlight(id: '${_nextId++}', pageIndex: area.pageIndex, rects: area.rects),
      ];
    });
  }

  List<PdfPageWidget> _formOn(BuildContext context, int pageIndex) => <PdfPageWidget>[
    if (pageIndex == 0) ...<PdfPageWidget>[
      PdfPageWidget(
        rect: _nameField,
        child: TextField(
          controller: _name,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _sign(),
          decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder()),
        ),
      ),
      PdfPageWidget(
        rect: _signButton,
        child: FilledButton.icon(
          icon: const Icon(Icons.draw_outlined),
          label: const Text('Sign'),
          onPressed: _sign,
        ),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final bool supported = PDFView.arePageWidgetsSupported();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Form on a page'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Remove highlights',
            icon: const Icon(Icons.format_color_reset_outlined),
            onPressed: _highlights.isEmpty
                ? null
                : () => setState(() => _highlights = const <PdfAnnotation>[]),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (!supported)
            ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'This viewer cannot show widgets on pages, so the form is missing. '
                  'Select text to try the Highlight action.',
                ),
              ),
            ),
          Expanded(
            child: PDFView(
              source: DemoDocuments.searchable.source,
              annotations: _highlights,
              pageWidgetsBuilder: _formOn,
              selectionActions: <PdfSelectionAction>[
                PdfSelectionAction(title: 'Highlight', onPressed: _highlight),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
