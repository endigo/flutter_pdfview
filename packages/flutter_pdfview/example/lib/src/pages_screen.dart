import 'dart:async';

import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_documents.dart';
import 'reader_screen.dart';

/// Every page of a document in a grid, drawn without a viewer. Tap a page to read on
/// from there.
class PagesScreen extends StatefulWidget {
  const PagesScreen({super.key, required this.document});

  final DemoDocument document;

  @override
  State<PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends State<PagesScreen> {
  late Future<PdfDocument> _opening;

  @override
  void initState() {
    super.initState();
    _opening = PdfDocument.open(widget.document.source);
  }

  @override
  void didUpdateWidget(PagesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document.source == widget.document.source) return;
    unawaited(_close(_opening));
    _opening = PdfDocument.open(widget.document.source);
  }

  static Future<void> _close(Future<PdfDocument> opening) async {
    final PdfDocument document;
    try {
      document = await opening;
    } on PdfDocumentException {
      return;
    }
    try {
      await document.close();
    } on PdfDocumentException catch (error) {
      debugPrint('Closing the page grid failed: $error');
    }
  }

  @override
  void dispose() {
    unawaited(_close(_opening));
    super.dispose();
  }

  void _read(int page) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext context) => ReaderScreen(
          title: widget.document.title,
          source: widget.document.source,
          initial: PdfReadingState(page: page),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.document.title)),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      body: FutureBuilder<PdfDocument>(
        key: ObjectKey(_opening),
        future: _opening,
        builder: (BuildContext context, AsyncSnapshot<PdfDocument> snapshot) {
          if (snapshot.error case final Object error) return _Failure(error);
          final PdfDocument? document = snapshot.data;
          if (document == null) return const Center(child: CircularProgressIndicator());
          return _PageGrid(document: document, onTap: _read);
        },
      ),
    );
  }
}

class _PageGrid extends StatelessWidget {
  const _PageGrid({required this.document, required this.onTap});

  final PdfDocument document;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      child: GridView.builder(
        primary: true,
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 160,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.62,
        ),
        itemCount: document.pageCount,
        itemBuilder: (BuildContext context, int index) => Semantics(
          button: true,
          label: 'Page ${index + 1}',
          excludeSemantics: true,
          onTap: () => onTap(index),
          child: GestureDetector(
            onTap: () => onTap(index),
            child: Column(
              children: <Widget>[
                Expanded(
                  child: PdfPageThumbnail(
                    document: document,
                    pageIndex: index,
                    errorBuilder: (_, _, VoidCallback retry) => Center(
                      child: IconButton(
                        tooltip: 'Draw page ${index + 1} again',
                        icon: const Icon(Icons.refresh),
                        onPressed: retry,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text('${index + 1}'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure(this.error);

  final Object error;

  @override
  Widget build(BuildContext context) {
    final bool unsupported = switch (error) {
      PdfDocumentException(error: PdfDocumentError.unsupported) => true,
      _ => false,
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          unsupported ? 'This engine cannot draw pages without a viewer.' : '$error',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
