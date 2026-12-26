import 'dart:async';

import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_documents.dart';

/// The text of the page on screen, below the page. Tap a word to mark it in both.
class PageTextScreen extends StatefulWidget {
  const PageTextScreen({super.key, required this.document});

  final DemoDocument document;

  @override
  State<PageTextScreen> createState() => _PageTextScreenState();
}

class _PageTextScreenState extends State<PageTextScreen> {
  late final Future<PdfDocument> _opening = PdfDocument.open(widget.document.source);

  static const String _unsupported = 'This engine cannot read the text of a page.';

  int _page = 0;
  PdfTextPage? _text;
  String? _failure;
  ({int start, int end})? _word;

  @override
  void initState() {
    super.initState();
    unawaited(_showText(0));
  }

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  Future<void> _close() async {
    try {
      await (await _opening).close();
    } on PdfDocumentException catch (error) {
      debugPrint('Closing the document failed: $error');
    }
  }

  Future<void> _showText(int page) async {
    setState(() {
      _page = page;
      _text = null;
      _failure = null;
      _word = null;
    });
    PdfTextPage? text;
    String? failure;
    try {
      final PdfDocument document = await _opening;
      if (document.isTextSupported) {
        text = await document.pageText(page);
      } else {
        failure = _unsupported;
      }
    } on PdfDocumentException catch (error) {
      failure = error.error == PdfDocumentError.unsupported ? _unsupported : '$error';
    }
    if (!mounted || page != _page) return;
    setState(() {
      _text = text;
      _failure = failure;
    });
  }

  Future<void> _markWord(int page, Offset position) async {
    if (page != _page) await _showText(page);
    if (!mounted || page != _page) return;
    setState(() => _word = _text?.wordAt(position, slop: 4));
  }

  @override
  Widget build(BuildContext context) {
    final PdfTextPage? text = _text;
    final ({int start, int end})? word = _word;
    return Scaffold(
      appBar: AppBar(title: const Text('Text of a page')),
      body: Column(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: PDFView(
              source: widget.document.source,
              enableDoubleTap: false,
              annotations: <PdfAnnotation>[
                if (text != null && word != null)
                  PdfHighlight(
                    id: 'word',
                    pageIndex: _page,
                    rects: text.rectsOf(word.start, word.end),
                  ),
              ],
              onPageTap: (int page, Offset position) => unawaited(_markWord(page, position)),
              onPageChanged: (int? page, _) {
                if (page != null && page != _page) unawaited(_showText(page));
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            flex: 2,
            child: SafeArea(
              top: false,
              child: switch ((text, _failure)) {
                (_, final String failure) => Center(child: Text(failure)),
                (null, _) => const Center(child: CircularProgressIndicator()),
                (final PdfTextPage text, _) => _MarkedText(
                  page: _page,
                  text: text.text,
                  word: word,
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MarkedText extends StatelessWidget {
  const _MarkedText({required this.page, required this.text, required this.word});

  final int page;
  final String text;
  final ({int start, int end})? word;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final (:int start, :int end) = word ?? (start: 0, end: 0);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text('Page ${page + 1}. Tap a word on it.', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        if (text.trim().isEmpty)
          const Text('This page has no text.')
        else
          SelectableText.rich(
            TextSpan(
              children: <InlineSpan>[
                TextSpan(text: text.substring(0, start)),
                TextSpan(
                  text: text.substring(start, end),
                  style: TextStyle(
                    color: theme.colorScheme.onTertiaryContainer,
                    backgroundColor: theme.colorScheme.tertiaryContainer,
                  ),
                ),
                TextSpan(text: text.substring(end)),
              ],
            ),
          ),
      ],
    );
  }
}
