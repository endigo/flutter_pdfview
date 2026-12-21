import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

import 'contents_panel.dart';
import 'display_settings.dart';

/// A complete reader built from `PDFView` and `PDFViewController`: page slider
/// and go-to-page, contents, zoom, display settings, find in document, password
/// prompting and screenshots. Tap the page to hide the controls.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.title,
    required this.source,
    this.initial,
    this.onChanged,
    this.searchHint,
    this.passwordHint,
  });

  final PdfReadingState? initial;
  final ValueChanged<PdfReadingState>? onChanged;
  final String title;
  final PdfSource source;

  /// Prefills the search field.
  final String? searchHint;

  /// Shown in the unlock dialog, so the demo can be unlocked.
  final String? passwordHint;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  static const double _minZoom = 1;
  static const double _maxZoom = 4;

  PDFViewController? _controller;
  int _pages = 0;
  late PdfReadingState _reading = widget.initial ?? PdfReadingState();
  int get _page => _reading.page;

  void _save(PdfReadingState reading) {
    _reading = reading;
    widget.onChanged?.call(reading);
  }

  bool _rendered = false;

  /// Share of a network download received, while it is known; then null.
  double? _downloadProgress;

  /// PDFView shows the download error and Retry from `errorBuilder`.
  bool _downloadFailed = false;
  String? _error;
  bool _locked = false;
  bool _askingPassword = false;
  bool _controlsVisible = true;
  PdfCapabilities? _capabilities;

  /// Null until it is read, and where the engine cannot read outlines.
  List<PdfOutlineEntry>? _outline;

  DisplaySettings get _display => _reading.preferences;

  /// The page a reopened document starts at.
  late int _openAt = _page;

  bool _searching = false;
  late final TextEditingController _query = TextEditingController(text: widget.searchHint);
  final FocusNode _queryFocus = FocusNode();
  int _matchIndex = -1;
  int _matchTotal = 0;

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ events

  Future<void> _onViewCreated(PDFViewController controller) async {
    // Any download is done; the viewer opens the document until onRender.
    setState(() {
      _controller = controller;
      _downloadProgress = null;
    });
    final PdfCapabilities capabilities = await controller.getCapabilities();
    if (mounted && controller == _controller) {
      setState(() => _capabilities = capabilities);
    }
  }

  void _onRender(int? pages) {
    setState(() {
      _rendered = true;
      _locked = false;
      _error = null;
      _pages = pages ?? 0;
    });
    _loadOutline();
  }

  /// 100% is the fitted page. On iOS its scale changes with rotation, so it
  /// is read when a preset is chosen.
  Future<void> _zoomTo(double factor) async {
    final PDFViewController? controller = _controller;
    if (controller == null) {
      return;
    }
    await controller.setScale(factor * await controller.getFitScale());
  }

  Future<void> _loadOutline() async {
    final PDFViewController? controller = _controller;
    if (controller == null || !await controller.isOutlineSupported()) {
      return;
    }
    final List<PdfOutlineEntry> outline = await controller.getOutline();
    if (mounted && controller == _controller) {
      setState(() => _outline = outline);
    }
  }

  void _onError(dynamic error) {
    // A locked document also reports onError; the unlock prompt covers it.
    if (_locked) {
      return;
    }
    if (_controller == null && widget.source is NetworkPdfSource) {
      setState(() => _downloadFailed = true);
      return;
    }
    setState(() => _error = '$error');
  }

  Future<void> _onPasswordRequired(PDFPasswordFailure failure) async {
    setState(() => _locked = true);
    if (_askingPassword) {
      return;
    }
    _askingPassword = true;
    final String? password = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) =>
          _UnlockDialog(retry: failure == PDFPasswordFailure.incorrect, hint: widget.passwordHint),
    );
    _askingPassword = false;
    if (password != null && mounted) {
      // Reopens the document inside the same view; a wrong password calls
      // onPasswordRequired again with PDFPasswordFailure.incorrect.
      await _controller?.unlock(password);
    }
  }

  // ----------------------------------------------------------------- actions

  Future<void> _goToPage(int page) async {
    if (_pages == 0) {
      return;
    }
    await _controller?.setPage(page.clamp(0, _pages - 1), withAnimation: true);
  }

  Future<void> _showBookmarks() async {
    final List<int> pages = _reading.bookmarks.toList()..sort();
    final int? page = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: pages.length,
          itemBuilder: (BuildContext context, int index) {
            final int page = pages[index];
            return ListTile(
              leading: const Icon(Icons.bookmark),
              title: Text('Page ${page + 1}'),
              selected: page == _page,
              enabled: page < _pages,
              onTap: () => Navigator.pop(context, page),
            );
          },
        ),
      ),
    );
    if (page != null && mounted) await _goToPage(page);
  }

  Future<void> _askForPage() async {
    final int? page = await showDialog<int>(
      context: context,
      builder: (BuildContext context) => _GoToPageDialog(pages: _pages, current: _page),
    );
    if (page != null) {
      await _goToPage(page);
    }
  }

  Future<void> _openContents() async {
    final PdfOutlineEntry? entry = await showContents(context, _outline!);
    if (entry != null) {
      await _goToPage(entry.pageIndex!);
    }
  }

  Future<void> _zoomBy(double factor) async {
    final PDFViewController? controller = _controller;
    if (controller == null) {
      return;
    }
    final double scale = await controller.getScale();
    // On iOS a fitted page does not have scale 1, and PDFKit keeps the limits.
    final bool relative = defaultTargetPlatform != TargetPlatform.iOS;
    await controller.setScale(
      relative ? (scale * factor).clamp(_minZoom, _maxZoom) : scale * factor,
    );
  }

  Future<void> _screenshot() async {
    final String path = await _controller?.getScreenshot('page-${_page + 1}.png') ?? '';
    if (!mounted) {
      return;
    }
    if (path.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not capture the page.')));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('Page ${_page + 1}'),
        content: Image.file(File(path)),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  void _setDisplay(DisplaySettings display) {
    setState(() {
      // The fit and the scroll direction are applied when the native view is
      // created: the ValueKey on PDFView changes with them, so the document
      // reopens, at the same page. Everything else changes in place.
      if (display.fitPolicy != _display.fitPolicy || display.horizontal != _display.horizontal) {
        _openAt = _page;
        _controller = null;
        _downloadProgress = null;
        _downloadFailed = false;
        _error = null;
        _rendered = false;
        _pages = 0;
      }
      _save(_reading.copyWith(preferences: display));
    });
  }

  void _openSearch() {
    setState(() => _searching = true);
    // Autofocus would lose to the viewer if the user clicked in it before.
    _queryFocus.requestFocus();
  }

  Future<void> _search() async {
    final String query = _query.text.trim();
    final List<PdfTextMatch> matches = await _controller?.searchText(query) ?? <PdfTextMatch>[];
    if (mounted && query.isNotEmpty && matches.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('No matches for “$query”.')));
    }
  }

  Future<void> _closeSearch() async {
    setState(() => _searching = false);
    await _controller?.clearSearch();
  }

  // ------------------------------------------------------------------ layout

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: _searching ? _searchBar() : _titleBar(),
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: PDFView(
              key: ValueKey<(FitPolicy, bool)>((_display.fitPolicy, _display.horizontal)),
              source: widget.source,
              defaultPage: _openAt,
              fitPolicy: _display.fitPolicy,
              swipeHorizontal: _display.horizontal,
              pageMode: _display.pageMode,
              rtl: _display.rtl,
              colorMode: _display.colorMode,
              backgroundColor: colors.surfaceContainerHighest,
              minZoom: _minZoom,
              maxZoom: _maxZoom,
              // One indicator, below, covers the download and the native opening.
              onDownloadProgress: (int received, int? total) =>
                  setState(() => _downloadProgress = total == null ? null : received / total),
              errorBuilder: (BuildContext context, Object error, VoidCallback retry) => _ErrorPanel(
                message: '$error',
                retry: () {
                  setState(() {
                    _downloadFailed = false;
                    _downloadProgress = null;
                  });
                  retry();
                },
              ),
              onViewCreated: _onViewCreated,
              onRender: _onRender,
              onError: _onError,
              onPasswordRequired: _onPasswordRequired,
              onPageChanged: (int? page, int? total) => setState(() {
                if (page != null && page >= 0 && page != _page) {
                  _save(_reading.copyWith(page: page));
                }
                _pages = total ?? _pages;
              }),
              onTap: () => setState(() => _controlsVisible = !_controlsVisible),
              onSearchResultChanged: (int index, int total) => setState(() {
                _matchIndex = index;
                _matchTotal = total;
              }),
            ),
          ),
          if (!_rendered && _error == null && !_locked && !_downloadFailed)
            Center(child: CircularProgressIndicator(value: _downloadProgress)),
          if (_error != null) _ErrorPanel(message: _error!),
          if (_locked && !_rendered)
            _LockedPanel(onUnlock: () => _onPasswordRequired(PDFPasswordFailure.missing)),
          if (_rendered) ..._controls(colors),
        ],
      ),
    );
  }

  PreferredSizeWidget _titleBar() {
    return AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(widget.title, overflow: TextOverflow.ellipsis),
          if (_rendered && _pages > 0)
            Text('Page ${_page + 1} of $_pages', style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
      actions: <Widget>[
        IconButton(
          tooltip: _capabilities?.supportsSearch == false
              ? 'No text layer on this device or engine'
              : 'Find in document',
          icon: const Icon(Icons.search),
          onPressed: _capabilities?.supportsSearch == true && _rendered ? _openSearch : null,
        ),
        IconButton(
          tooltip: switch (_outline) {
            null => 'This engine cannot read contents',
            [] => 'This document has no contents',
            _ => 'Contents',
          },
          icon: const Icon(Icons.toc),
          onPressed: _rendered && (_outline?.isNotEmpty ?? false) ? _openContents : null,
        ),
        IconButton(
          tooltip: 'Display settings',
          icon: const Icon(Icons.tune),
          onPressed: () => showDisplaySettings(
            context,
            capabilities: _capabilities,
            settings: _display,
            onChanged: _setDisplay,
          ),
        ),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (String action) {
            switch (action) {
              case 'page':
                _askForPage();
              case 'bookmark':
                setState(() => _save(_reading.toggleBookmark()));
              case 'bookmarks':
                _showBookmarks();
              case 'shot':
                _screenshot();
            }
          },
          itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: 'page',
              enabled: _rendered,
              child: const Text('Go to page…'),
            ),
            PopupMenuItem<String>(
              value: 'bookmark',
              enabled: _rendered,
              child: Text(_reading.bookmarks.contains(_page) ? 'Remove bookmark' : 'Bookmark page'),
            ),
            PopupMenuItem<String>(
              value: 'bookmarks',
              enabled: _rendered && _reading.bookmarks.isNotEmpty,
              child: Text('Bookmarks (${_reading.bookmarks.length})'),
            ),
            PopupMenuItem<String>(
              value: 'shot',
              enabled: _rendered,
              child: const Text('Screenshot'),
            ),
          ],
        ),
      ],
    );
  }

  PreferredSizeWidget _searchBar() {
    final String count = _matchTotal == 0
        ? ''
        : '${_matchIndex < 0 ? 0 : _matchIndex + 1} / $_matchTotal';
    return AppBar(
      leading: IconButton(
        tooltip: 'Close search',
        icon: const Icon(Icons.close),
        onPressed: _closeSearch,
      ),
      title: TextField(
        controller: _query,
        focusNode: _queryFocus,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(hintText: 'Find in document', border: InputBorder.none),
        onSubmitted: (_) => _search(),
      ),
      actions: <Widget>[
        if (count.isNotEmpty)
          Center(child: Text(count, style: Theme.of(context).textTheme.labelLarge)),
        IconButton(
          tooltip: 'Previous match',
          icon: const Icon(Icons.keyboard_arrow_up),
          onPressed: _matchTotal > 0 ? () => _controller?.previousMatch() : null,
        ),
        IconButton(
          tooltip: 'Next match',
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: _matchTotal > 0 ? () => _controller?.nextMatch() : _search,
        ),
      ],
    );
  }

  List<Widget> _controls(ColorScheme colors) {
    final bool showSlider = _pages > 1;
    return <Widget>[
      Positioned(
        right: 16,
        bottom: showSlider ? 96 : 24,
        child: _Fade(
          visible: _controlsVisible,
          child: Column(
            children: <Widget>[
              Material(
                elevation: 2,
                color: colors.surfaceContainer,
                shape: const CircleBorder(),
                child: PdfZoomPresets(tooltip: 'Zoom presets', onSelected: _zoomTo),
              ),
              const SizedBox(height: 8),
              FloatingActionButton.small(
                heroTag: 'zoom-in',
                tooltip: 'Zoom in',
                onPressed: () => _zoomBy(1.5),
                child: const Icon(Icons.zoom_in),
              ),
              const SizedBox(height: 8),
              FloatingActionButton.small(
                heroTag: 'zoom-out',
                tooltip: 'Zoom out',
                onPressed: () => _zoomBy(1 / 1.5),
                child: const Icon(Icons.zoom_out),
              ),
            ],
          ),
        ),
      ),
      if (showSlider)
        Positioned(
          left: 12,
          right: 12,
          bottom: 16,
          child: _Fade(
            visible: _controlsVisible,
            child: Material(
              elevation: 3,
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(28),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      tooltip: 'Previous page',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: _page > 0 ? () => _goToPage(_page - 1) : null,
                    ),
                    Expanded(
                      child: PdfPageScrubber(
                        page: _page,
                        pageCount: _pages,
                        onPageSelected: _goToPage,
                      ),
                    ),
                    Text(
                      '${(_reading.progress(_pages) * 100).round()}%',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    TextButton(onPressed: _askForPage, child: Text('${_page + 1} / $_pages')),
                    IconButton(
                      tooltip: 'Next page',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: _page < _pages - 1 ? () => _goToPage(_page + 1) : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ];
  }
}

/// Fades controls in and out without changing the PDF view's size.
class _Fade extends StatelessWidget {
  const _Fade({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: child,
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, this.retry});

  final VoidCallback? retry;

  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.error_outline, size: 48, color: theme.colorScheme.error),
              const SizedBox(height: 16),
              Text('This document could not be opened', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
              const SizedBox(height: 24),
              if (retry != null) FilledButton(onPressed: retry, child: const Text('Retry')),
              FilledButton.tonal(
                onPressed: () => Navigator.maybePop(context),
                child: const Text('Back'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LockedPanel extends StatelessWidget {
  const _LockedPanel({required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.lock_outline, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text('This document is password-protected', style: theme.textTheme.titleMedium),
            const SizedBox(height: 24),
            FilledButton(onPressed: onUnlock, child: const Text('Unlock')),
          ],
        ),
      ),
    );
  }
}

class _UnlockDialog extends StatefulWidget {
  const _UnlockDialog({required this.retry, this.hint});

  final bool retry;
  final String? hint;

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  final TextEditingController _password = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: Text(widget.retry ? 'Wrong password' : 'Password required'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TextField(
            controller: _password,
            autofocus: true,
            obscureText: _obscure,
            onSubmitted: (String value) => Navigator.pop(context, value),
            decoration: InputDecoration(
              labelText: 'Password',
              errorText: widget.retry ? 'That password did not open the document.' : null,
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          if (widget.hint != null) ...<Widget>[
            const SizedBox(height: 12),
            Text('Demo password: ${widget.hint}', style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _password.text),
          child: const Text('Unlock'),
        ),
      ],
    );
  }
}

class _GoToPageDialog extends StatefulWidget {
  const _GoToPageDialog({required this.pages, required this.current});

  final int pages;
  final int current;

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  late final TextEditingController _page = TextEditingController(text: '${widget.current + 1}');
  String? _error;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _submit() {
    final int? page = int.tryParse(_page.text);
    if (page == null || page < 1 || page > widget.pages) {
      setState(() => _error = 'Enter a page from 1 to ${widget.pages}');
      return;
    }
    Navigator.pop(context, page - 1);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Go to page'),
      content: TextField(
        controller: _page,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(labelText: 'Page (1–${widget.pages})', errorText: _error),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Go')),
      ],
    );
  }
}
