import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

import 'demo_documents.dart';
import 'engine_limits.dart';
import 'widgets.dart';

/// Every `PDFView` option as a live control, the callbacks it fires, and the
/// code for the current configuration.
class PlaygroundScreen extends StatefulWidget {
  const PlaygroundScreen({super.key});

  @override
  State<PlaygroundScreen> createState() => _PlaygroundScreenState();
}

class _PlaygroundScreenState extends State<PlaygroundScreen> {
  static const List<DemoDocument> _documents = <DemoDocument>[
    DemoDocuments.guide,
    DemoDocuments.links,
    DemoDocuments.landscape,
    DemoDocuments.searchable,
  ];

  static const Map<String, Color?> _backgrounds = <String, Color?>{
    'Default': null,
    'Grey': Color(0xFFE0E0E0),
    'Black': Color(0xFF000000),
    'Sepia': Color(0xFFF4ECD8),
  };

  static const List<PdfAnnotation> _sampleMarks = <PdfAnnotation>[
    PdfHighlight(id: 'highlight', pageIndex: 0, rects: <Rect>[Rect.fromLTRB(40, 60, 240, 90)]),
    PdfMarker(id: 'marker', pageIndex: 0, position: Offset(60, 130), color: Color(0xFFE53935)),
  ];

  DemoDocument _document = DemoDocuments.guide;

  // Applied at runtime, without recreating the native view.
  PdfPageMode _pageMode = PdfPageMode.single;
  bool _rtl = false;
  bool _enableDoubleTap = true;
  PdfColorMode _colorMode = PdfColorMode.system;
  bool _enableSwipe = true;
  PageAlignment _pageAlignment = PageAlignment.center;
  RangeValues _zoom = const RangeValues(1, 4);
  String _background = 'Default';

  /// Bumped when the background goes back to the default. Clearing
  /// backgroundColor at runtime keeps the previous color (by design), so the
  /// view is recreated instead.
  int _backgroundResets = 0;
  bool _preventLinkNavigation = false;
  bool _enableTextSelection = true;
  bool _enableCopy = true;
  bool _pageFling = true;
  bool _pageSnap = true;
  bool _animatePageChanges = true;
  bool _annotations = false;

  // Applied when the native view is created.
  FitPolicy _fitPolicy = FitPolicy.WIDTH;
  bool _autoSpacing = true;
  int? _spacing;
  bool _swipeHorizontal = false;
  bool _showScrollIndicators = false;

  int _viewsCreated = 0;
  bool _logDraw = false;
  DateTime _lastDraw = DateTime.fromMillisecondsSinceEpoch(0);
  final List<ViewerEvent> _events = <ViewerEvent>[];

  /// Changes whenever a creation-time option changes, which recreates the view.
  Key get _viewKey => ValueKey<Object>(
    <Object?>[
      _document.asset,
      _fitPolicy,
      _autoSpacing,
      _spacing,
      _swipeHorizontal,
      _showScrollIndicators,
      _backgroundResets,
    ].join('|'),
  );

  void _log(String name, [String detail = '']) {
    setState(() {
      _events.add(ViewerEvent(name, detail));
      if (_events.length > 200) {
        _events.removeAt(0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Playground'),
          actions: <Widget>[
            PopupMenuButton<DemoDocument>(
              tooltip: 'Document',
              icon: const Icon(Icons.description_outlined),
              initialValue: _document,
              onSelected: (DemoDocument document) => setState(() => _document = document),
              itemBuilder: (BuildContext context) => <PopupMenuEntry<DemoDocument>>[
                for (final DemoDocument document in _documents)
                  PopupMenuItem<DemoDocument>(value: document, child: Text(document.title)),
              ],
            ),
          ],
        ),
        body: Column(
          children: <Widget>[
            Expanded(
              flex: 5,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(child: _viewer()),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.layers_outlined, size: 18),
                      label: Text(
                        'Native view created $_viewsCreated×',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Material(
              color: theme.colorScheme.surfaceContainer,
              child: const TabBar(
                tabs: <Tab>[
                  Tab(text: 'Options'),
                  Tab(text: 'Events'),
                  Tab(text: 'Code'),
                ],
              ),
            ),
            Expanded(
              flex: 6,
              child: TabBarView(
                children: <Widget>[
                  _options(theme),
                  EventLog(events: _events, onClear: () => setState(_events.clear)),
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: CodeBlock(_code()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _viewer() {
    return PDFView(
      key: _viewKey,
      source: _document.source,
      pageMode: _pageMode,
      rtl: _rtl,
      enableDoubleTap: _enableDoubleTap,
      colorMode: _colorMode,
      enableSwipe: _enableSwipe,
      pageAlignment: _pageAlignment,
      minZoom: _zoom.start,
      maxZoom: _zoom.end,
      backgroundColor: _backgrounds[_background],
      preventLinkNavigation: _preventLinkNavigation,
      enableTextSelection: _enableTextSelection,
      enableCopy: _enableCopy,
      pageFling: _pageFling,
      pageSnap: _pageSnap,
      animatePageChanges: _animatePageChanges,
      annotations: _annotations ? _sampleMarks : const <PdfAnnotation>[],
      fitPolicy: _fitPolicy,
      autoSpacing: _autoSpacing,
      spacing: _spacing,
      swipeHorizontal: _swipeHorizontal,
      showScrollIndicators: _showScrollIndicators,
      onViewCreated: (PDFViewController controller) {
        setState(() => _viewsCreated++);
        _log('onViewCreated');
      },
      onLoadComplete: (int? pages) => _log('onLoadComplete', '$pages pages'),
      onRender: (int? pages) => _log('onRender', '$pages pages'),
      onPageChanged: (int? page, int? total) => _log('onPageChanged', 'page $page of $total'),
      onError: (dynamic error) => _log('onError', '$error'),
      onPageError: (int? page, dynamic error) => _log('onPageError', 'page $page: $error'),
      onPasswordRequired: (PDFPasswordFailure failure) => _log('onPasswordRequired', failure.name),
      onLinkHandler: (String? uri) => _log('onLinkHandler', uri ?? ''),
      onTap: () => _log('onTap'),
      onPageTap: (int page, Offset position) => _log(
        'onPageTap',
        'page $page at ${position.dx.toStringAsFixed(0)}, ${position.dy.toStringAsFixed(0)}',
      ),
      onAnnotationTap: (PdfAnnotation annotation) => _log('onAnnotationTap', annotation.id),
      onTextSelectionChanged: (String? text) => _log('onTextSelectionChanged', text ?? '(cleared)'),
      onSearchResultChanged: (int index, int total) =>
          _log('onSearchResultChanged', 'match $index of $total'),
      onDraw: (double x, double y, double scale) {
        final DateTime now = DateTime.now();
        // onDraw fires on every frame of a scroll; sample it.
        if (_logDraw && now.difference(_lastDraw).inMilliseconds > 400) {
          _lastDraw = now;
          _log(
            'onDraw',
            'x ${x.toStringAsFixed(0)}, y ${y.toStringAsFixed(0)}, '
                'scale ${scale.toStringAsFixed(2)}',
          );
        }
      },
    );
  }

  Widget _options(ThemeData theme) {
    return ListView(
      key: const Key('playground-options'),
      padding: const EdgeInsets.only(bottom: 24),
      children: <Widget>[
        const _GroupHeader(
          title: 'Live',
          subtitle: 'Applied to the open document; the view is not recreated.',
        ),
        _Choice<PdfPageMode>(
          label: 'pageMode',
          value: _pageMode,
          values: PdfPageMode.values,
          name: (PdfPageMode mode) => mode.name,
          enabled: EngineLimits.twoPages == null,
          note: 'Everywhere but the PDFium engine.',
          onChanged: (PdfPageMode mode) => setState(() => _pageMode = mode),
        ),
        _Switch(
          'rtl',
          _rtl,
          (bool v) => setState(() => _rtl = v),
          enabled: EngineLimits.rtl == null,
          subtitle:
              'Horizontal paging and pairs of pages. Not on Android’s default engine or PDFium.',
        ),
        _Choice<PdfColorMode>(
          label: 'colorMode',
          value: _colorMode,
          values: PdfColorMode.values,
          name: (PdfColorMode mode) => mode.name,
          onChanged: (PdfColorMode mode) => setState(() => _colorMode = mode),
        ),
        _Choice<PageAlignment>(
          label: 'pageAlignment',
          value: _pageAlignment,
          values: PageAlignment.values,
          name: (PageAlignment alignment) => alignment.name,
          onChanged: (PageAlignment alignment) => setState(() => _pageAlignment = alignment),
        ),
        _Choice<String>(
          label: 'backgroundColor',
          value: _background,
          values: _backgrounds.keys.toList(),
          name: (String name) => name,
          onChanged: (String name) => setState(() {
            if (_backgrounds[name] == null && _backgrounds[_background] != null) {
              _backgroundResets++;
            }
            _background = name;
          }),
        ),
        ListTile(
          dense: true,
          title: Text(
            'minZoom ${_zoom.start.toStringAsFixed(1)} · maxZoom ${_zoom.end.toStringAsFixed(1)}',
          ),
          subtitle: RangeSlider(
            values: _zoom,
            min: 0.5,
            max: 8,
            divisions: 15,
            onChanged: (RangeValues zoom) => setState(() => _zoom = zoom),
          ),
        ),
        _Switch('enableSwipe', _enableSwipe, (bool v) => setState(() => _enableSwipe = v)),
        _Switch(
          'enableDoubleTap',
          _enableDoubleTap,
          (bool v) => setState(() => _enableDoubleTap = v),
          subtitle: 'Double tap to zoom.',
        ),
        _Switch(
          'enableTextSelection',
          _enableTextSelection,
          (bool v) => setState(() => _enableTextSelection = v),
        ),
        _Switch('enableCopy', _enableCopy, (bool v) => setState(() => _enableCopy = v)),
        _Switch(
          'preventLinkNavigation',
          _preventLinkNavigation,
          (bool v) => setState(() => _preventLinkNavigation = v),
          subtitle: 'Links go to onLinkHandler instead of the browser.',
        ),
        _Switch(
          'pageFling',
          _pageFling,
          (bool v) => setState(() => _pageFling = v),
          subtitle: 'Everywhere but the default Android engine.',
        ),
        _Switch(
          'pageSnap',
          _pageSnap,
          (bool v) => setState(() => _pageSnap = v),
          subtitle: 'Everywhere but iOS and the default Android engine.',
        ),
        _Switch(
          'animatePageChanges',
          _animatePageChanges,
          (bool v) => setState(() => _animatePageChanges = v),
          enabled: EngineLimits.horizontal == null,
          subtitle: 'With swipeHorizontal. Off: the next page is just there.',
        ),
        _Switch(
          'annotations',
          _annotations,
          (bool v) => setState(() => _annotations = v),
          subtitle: 'A highlight and a marker on the first page. Tap them.',
        ),
        const _GroupHeader(
          title: 'On creation',
          subtitle: 'Changing these recreates the native view (watch the counter).',
        ),
        _Choice<FitPolicy>(
          label: 'fitPolicy',
          value: _fitPolicy,
          values: FitPolicy.values,
          name: (FitPolicy policy) => policy.name,
          onChanged: (FitPolicy policy) => setState(() => _fitPolicy = policy),
        ),
        _Switch('autoSpacing', _autoSpacing, (bool v) => setState(() => _autoSpacing = v)),
        ListTile(
          dense: true,
          title: Text('spacing: ${_spacing ?? 'platform default'}'),
          subtitle: Slider(
            value: (_spacing ?? -1).toDouble(),
            min: -1,
            max: 32,
            divisions: 33,
            onChanged: (double v) => setState(() => _spacing = v < 0 ? null : v.round()),
          ),
        ),
        _Switch(
          'swipeHorizontal',
          _swipeHorizontal,
          (bool v) => setState(() => _swipeHorizontal = v),
          enabled: EngineLimits.horizontal == null,
          subtitle: 'Everywhere but the default Android engine.',
        ),
        _Switch(
          'showScrollIndicators',
          _showScrollIndicators,
          (bool v) => setState(() => _showScrollIndicators = v),
        ),
        const _GroupHeader(title: 'Event log'),
        _Switch(
          'Log onDraw',
          _logDraw,
          (bool v) => setState(() => _logDraw = v),
          subtitle: 'Fires on every scroll frame; sampled here.',
        ),
      ],
    );
  }

  /// The `PDFView` call for the current options, listing only non-defaults.
  String _code() {
    final List<String> lines = <String>["  source: PdfSource.asset('${_document.asset}'),"];
    void add(bool changed, String line) {
      if (changed) {
        lines.add('  $line,');
      }
    }

    add(_pageMode != PdfPageMode.single, 'pageMode: PdfPageMode.${_pageMode.name}');
    add(_rtl, 'rtl: true');
    add(_colorMode != PdfColorMode.system, 'colorMode: PdfColorMode.${_colorMode.name}');
    add(
      _pageAlignment != PageAlignment.center,
      'pageAlignment: PageAlignment.${_pageAlignment.name}',
    );
    final Color? background = _backgrounds[_background];
    add(
      background != null,
      'backgroundColor: const Color(0x${background?.toARGB32().toRadixString(16).toUpperCase()})',
    );
    add(_zoom.start != 1, 'minZoom: ${_zoom.start}');
    add(_zoom.end != 4, 'maxZoom: ${_zoom.end}');
    add(!_enableSwipe, 'enableSwipe: false');
    add(!_enableDoubleTap, 'enableDoubleTap: false');
    add(!_enableTextSelection, 'enableTextSelection: false');
    add(!_enableCopy, 'enableCopy: false');
    add(_preventLinkNavigation, 'preventLinkNavigation: true');
    add(_preventLinkNavigation, 'onLinkHandler: (uri) => openMyWay(uri)');
    add(!_pageFling, 'pageFling: false');
    add(!_pageSnap, 'pageSnap: false');
    add(!_animatePageChanges, 'animatePageChanges: false');
    add(_annotations, 'annotations: highlightsAndMarkers');
    add(_annotations, 'onAnnotationTap: (annotation) => open(annotation.id)');
    add(_fitPolicy != FitPolicy.WIDTH, 'fitPolicy: FitPolicy.${_fitPolicy.name}');
    add(!_autoSpacing, 'autoSpacing: false');
    add(_spacing != null, 'spacing: $_spacing');
    add(_swipeHorizontal, 'swipeHorizontal: true');
    add(_showScrollIndicators, 'showScrollIndicators: true');
    return 'PDFView(\n${lines.join('\n')}\n)';
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
          ),
          if (subtitle != null) Text(subtitle!, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch(this.label, this.value, this.onChanged, {this.subtitle, this.enabled = true});

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? subtitle;

  /// Whether the current engine has this option.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      dense: true,
      title: Text(label, style: const TextStyle(fontFamily: 'monospace')),
      subtitle: subtitle == null ? null : Text(subtitle!),
      value: value,
      onChanged: enabled ? onChanged : null,
    );
  }
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.values,
    required this.name,
    required this.onChanged,
    this.note,
    this.enabled = true,
  });

  final String label;
  final T value;
  final List<T> values;
  final String Function(T) name;
  final ValueChanged<T> onChanged;
  final String? note;

  /// Whether the current engine has this option.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      title: Text(label, style: const TextStyle(fontFamily: 'monospace')),
      subtitle: Wrap(
        spacing: 6,
        children: <Widget>[
          for (final T option in values)
            ChoiceChip(
              label: Text(name(option)),
              selected: option == value,
              onSelected: enabled ? (_) => onChanged(option) : null,
            ),
          if (note != null) Text(note!),
        ],
      ),
    );
  }
}
