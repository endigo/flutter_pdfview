import 'dart:async';

import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_documents.dart';

/// Marks of the app on top of a document: highlight selected text, place markers,
/// and tap a mark to remove it.
class AnnotateScreen extends StatefulWidget {
  const AnnotateScreen({super.key});

  @override
  State<AnnotateScreen> createState() => _AnnotateScreenState();
}

class _AnnotateScreenState extends State<AnnotateScreen> {
  static const List<(String, Color)> _colors = <(String, Color)>[
    ('Yellow', Color(0xFFFFD600)),
    ('Green', Color(0xFF43A047)),
    ('Red', Color(0xFFE53935)),
  ];

  PDFViewController? _controller;

  /// What is drawn. An app would store it with `toMap` and `PdfAnnotation.fromMap`.
  List<PdfAnnotation> _marks = const <PdfAnnotation>[];
  int _nextId = 0;
  Color _color = _colors.first.$2;
  bool _hasSelection = false;
  bool _placing = false;

  Future<void> _highlightSelection() async {
    final PDFViewController controller = _controller!;
    final List<PdfTextArea> areas = await controller.getSelectedTextAreas();
    await controller.clearSelection();
    if (!mounted) return;
    setState(() {
      _marks = <PdfAnnotation>[
        ..._marks,
        for (final PdfTextArea area in areas)
          PdfHighlight(
            id: '${_nextId++}',
            pageIndex: area.pageIndex,
            rects: area.rects,
            color: _color.withValues(alpha: 0.4),
          ),
      ];
    });
  }

  void _placeMarker(int pageIndex, Offset position) {
    if (!_placing) return;
    setState(() {
      _marks = <PdfAnnotation>[
        ..._marks,
        PdfMarker(id: '${_nextId++}', pageIndex: pageIndex, position: position, color: _color),
      ];
    });
  }

  void _remove(PdfAnnotation mark) {
    // The marks above it, to put it back below them.
    final List<String> above = <String>[
      for (final PdfAnnotation other
          in _marks.skipWhile((PdfAnnotation other) => other.id != mark.id).skip(1))
        other.id,
    ];
    setState(() {
      _marks = <PdfAnnotation>[
        for (final PdfAnnotation other in _marks)
          if (other.id != mark.id) other,
      ];
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(mark is PdfMarker ? 'Marker removed' : 'Highlight removed'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              // Only this mark: others may have come and gone since.
              if (!mounted || _marks.any((PdfAnnotation other) => other.id == mark.id)) return;
              setState(() {
                final int below = _marks.indexWhere(
                  (PdfAnnotation other) => above.contains(other.id),
                );
                _marks = <PdfAnnotation>[..._marks]
                  ..insert(below < 0 ? _marks.length : below, mark);
              });
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Highlights and markers'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Remove all',
            icon: const Icon(Icons.delete_outline),
            onPressed: _marks.isEmpty ? null : () => setState(() => _marks = const []),
          ),
        ],
      ),
      body: PDFView(
        source: DemoDocuments.searchable.source,
        annotations: _marks,
        onAnnotationTap: _remove,
        onPageTap: _placeMarker,
        // Without double taps to wait for, a marker can appear at once.
        enableDoubleTap: !_placing,
        onViewCreated: (PDFViewController controller) => _controller = controller,
        onTextSelectionChanged: (String? text) => setState(() => _hasSelection = text != null),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (final (String name, Color color) in _colors)
                    IconButton(
                      tooltip: name,
                      isSelected: color == _color,
                      icon: Icon(Icons.circle_outlined, color: color),
                      selectedIcon: Icon(Icons.check_circle, color: color),
                      onPressed: () => setState(() => _color = color),
                    ),
                ],
              ),
              FilterChip(
                avatar: const Icon(Icons.place_outlined),
                label: const Text('Tap to mark'),
                showCheckmark: false,
                selected: _placing,
                onSelected: (bool placing) => setState(() => _placing = placing),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.border_color_outlined),
                label: const Text('Highlight'),
                onPressed: _hasSelection ? () => unawaited(_highlightSelection()) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
