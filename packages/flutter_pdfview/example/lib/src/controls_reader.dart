part of 'showcase_screen.dart';

/// One live view retains native scrolling, selection and pinch zoom. Only seek
/// on release, even if the reader passes over several previews while dragging.
class ControlsReader extends StatefulWidget {
  const ControlsReader({super.key});

  @override
  State<ControlsReader> createState() => _ControlsReaderState();
}

class _ControlsReaderState extends State<ControlsReader> {
  PDFViewController? _controller;
  final Set<int> _bookmarks = <int>{};
  int _page = 0;
  int _pages = 0;
  double? _preview;
  bool _zooming = false;
  bool _busy = false;
  bool _dark = false;
  String? _error;

  bool get _ready => _controller != null && _pages > 0 && _error == null;

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _go(int page) async {
    if (!_ready || _busy || page < 0 || page >= _pages) return;
    setState(() => _busy = true);
    try {
      final bool? accepted = await _controller!.setPage(
        page,
        withAnimation: !MediaQuery.disableAnimationsOf(context),
      );
      if (accepted == false) _message('Could not open page ${page + 1}.');
    } catch (error) {
      _message('Could not change pages. $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _zoom(double factor) async {
    final PDFViewController? controller = _controller;
    if (!_ready || _zooming || controller == null) return;
    setState(() => _zooming = true);
    try {
      final double scale = await controller.getScale();
      // The native viewer clamps to its own fit scale and zoom limits.
      if (mounted && !await controller.setScale(scale * factor)) _message('Zoom unavailable.');
    } catch (error) {
      _message('Could not zoom. $error');
    } finally {
      if (mounted) setState(() => _zooming = false);
    }
  }

  Future<void> _pickPage() async {
    final int? index = await choosePage(context, _page, bookmarks: _bookmarks);
    if (index != null && mounted) await _go(index);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool saved = _bookmarks.contains(_page);
    final int target = _preview?.round() ?? _page;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Custom controls', overflow: TextOverflow.ellipsis),
        actions: <Widget>[
          IconButton(
            tooltip: saved ? 'Remove bookmark' : 'Bookmark page',
            icon: Icon(saved ? Icons.bookmark : Icons.bookmark_outline),
            onPressed: !_ready
                ? null
                : () => setState(() {
                    if (saved) {
                      _bookmarks.remove(_page);
                    } else {
                      _bookmarks.add(_page);
                    }
                  }),
          ),
          IconButton(
            tooltip: 'How it works',
            icon: const Icon(Icons.code),
            onPressed: () => showRecipe(context, ReaderShowcase.controls),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  PDFView(
                    source: Coast.english,
                    colorMode: _dark ? PdfColorMode.dark : PdfColorMode.light,
                    backgroundColor: colors.surfaceContainerHighest,
                    spacing: 12,
                    minZoom: 0.5,
                    onViewCreated: (PDFViewController value) => setState(() => _controller = value),
                    onRender: (int? pages) => setState(() => _pages = pages ?? 0),
                    onPageChanged: (int? index, int? total) => setState(() {
                      _page = index ?? _page;
                      _pages = total ?? _pages;
                    }),
                    onError: (dynamic error) => setState(() => _error = '$error'),
                  ),
                  if (_error != null)
                    Center(child: Text('Could not open document. $_error'))
                  else if (!_ready)
                    const Center(child: CircularProgressIndicator()),
                  if (_preview != null)
                    ColoredBox(
                      color: Colors.black54,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Image.asset(
                            Coast.preview(target),
                            height: 228,
                            gaplessPlayback: true,
                            semanticLabel: 'Preview page ${target + 1}',
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_ready) ...<Widget>[
              Row(
                children: <Widget>[
                  IconButton(
                    tooltip: 'Previous page',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _busy || _page == 0 ? null : () => _go(_page - 1),
                  ),
                  Expanded(
                    child: Slider(
                      value: _preview ?? _page.toDouble(),
                      max: _pages > 1 ? (_pages - 1).toDouble() : 1,
                      divisions: _pages > 1 ? _pages - 1 : null,
                      semanticFormatterCallback: (double value) =>
                          'Page ${value.round() + 1} of $_pages',
                      onChanged: _pages > 1 && !_busy
                          ? (double value) => setState(() => _preview = value)
                          : null,
                      onChangeEnd: (double value) {
                        setState(() => _preview = null);
                        _go(value.round());
                      },
                    ),
                  ),
                  Text('${target + 1} / $_pages'),
                  IconButton(
                    tooltip: 'Next page',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _busy || _page == _pages - 1 ? null : () => _go(_page + 1),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  IconButton(
                    tooltip: 'Choose a page',
                    onPressed: _busy ? null : _pickPage,
                    icon: Badge.count(
                      count: _bookmarks.length,
                      isLabelVisible: _bookmarks.isNotEmpty,
                      child: const Icon(Icons.grid_view),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zoom out',
                    icon: const Icon(Icons.zoom_out),
                    onPressed: _zooming ? null : () => _zoom(1 / 1.5),
                  ),
                  IconButton(
                    tooltip: 'Zoom in',
                    icon: const Icon(Icons.zoom_in),
                    onPressed: _zooming ? null : () => _zoom(1.5),
                  ),
                  IconButton(
                    tooltip: _dark ? 'Light pages' : 'Dark pages',
                    icon: Icon(_dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
                    onPressed: () => setState(() => _dark = !_dark),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
