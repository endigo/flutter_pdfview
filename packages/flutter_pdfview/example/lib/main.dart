/// Example app for [flutter_pdfview](https://pub.dev/packages/flutter_pdfview).
///
/// Home screen demos (see also `example/README.md`):
/// - Open PDF / landscape / remote / iPad-safe scroll
/// - Password-protected unlock (`demo-protected.pdf`)
/// - **Text search** (`TextSearchScreen` + `demo-text.pdf`) — iOS has a text
///   layer; Android shows an unsupported banner
/// - Corrupted PDF error path
///
/// Integration tests: `integration_test/password_test.dart`,
/// `integration_test/text_layer_test.dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:path_provider/path_provider.dart';

void main() => runApp(const MyApp());

/// Home screen of the example app: copies the bundled sample documents to disk
/// and offers a button per document.
class MyApp extends StatefulWidget {
  /// Creates the example app.
  ///
  /// When [loadDocuments] is false, asset copies and the remote PDF download are
  /// skipped. Widget tests use this so the home screen stays deterministic and
  /// does not hit the network or file system.
  const MyApp({super.key, this.loadDocuments = true});

  /// Whether [initState] should copy sample assets and download the remote PDF.
  final bool loadDocuments;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  String pathPDF = '';
  String landscapePathPdf = '';
  String remotePDFpath = '';
  String corruptedPathPDF = '';
  String protectedPathPDF = '';
  String textPathPDF = '';
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    if (!widget.loadDocuments) {
      return;
    }
    fromAsset('assets/corrupted.pdf', 'corrupted.pdf').then((f) {
      setState(() {
        corruptedPathPDF = f.path;
      });
    });
    fromAsset('assets/demo-link.pdf', 'demo.pdf').then((f) {
      setState(() {
        pathPDF = f.path;
      });
    });
    fromAsset('assets/demo-landscape.pdf', 'landscape.pdf').then((f) {
      setState(() {
        landscapePathPdf = f.path;
      });
    });
    fromAsset('assets/demo-protected.pdf', 'protected.pdf').then((f) {
      setState(() {
        protectedPathPDF = f.path;
      });
    });
    fromAsset('assets/demo-text.pdf', 'text.pdf').then((f) {
      setState(() {
        textPathPDF = f.path;
      });
    });

    createFileOfPdfUrl().then((f) {
      setState(() {
        remotePDFpath = f.path;
      });
    });
  }

  void _toggleThemeMode() {
    setState(() {
      switch (_themeMode) {
        case ThemeMode.light:
          _themeMode = ThemeMode.dark;
        case ThemeMode.dark:
          _themeMode = ThemeMode.system;
        case ThemeMode.system:
          _themeMode = ThemeMode.light;
      }
    });
  }

  IconData get _themeModeIcon {
    switch (_themeMode) {
      case ThemeMode.light:
        return Icons.light_mode;
      case ThemeMode.dark:
        return Icons.dark_mode;
      case ThemeMode.system:
        return Icons.brightness_auto;
    }
  }

  Future<File> createFileOfPdfUrl() async {
    final Completer<File> completer = Completer();
    debugPrint('Start download file from internet!');
    try {
      // 'https://berlin2017.droidcon.cod.newthinking.net/sites/global.droidcon.cod.newthinking.net/files/media/documents/Flutter%20-%2060FPS%20UI%20of%20the%20future%20%20-%20DroidconDE%2017.pdf';
      // final url = 'https://pdfkit.org/docs/guide.pdf';
      final url = 'http://www.pdf995.com/samples/pdf.pdf';
      final filename = url.substring(url.lastIndexOf('/') + 1);
      final request = await HttpClient().getUrl(Uri.parse(url));
      final response = await request.close();
      final bytes = await consolidateHttpClientResponseBytes(response);
      final dir = await getApplicationDocumentsDirectory();
      debugPrint('Download files');
      debugPrint('${dir.path}/$filename');
      final File file = File('${dir.path}/$filename');

      await file.writeAsBytes(bytes, flush: true);
      completer.complete(file);
    } catch (e) {
      throw Exception('Error parsing asset file!');
    }

    return completer.future;
  }

  Future<File> fromAsset(String asset, String filename) async {
    // To open from assets, you can copy them to the app storage folder, and the access them "locally"
    final Completer<File> completer = Completer();

    try {
      final dir = await getApplicationDocumentsDirectory();
      final File file = File('${dir.path}/$filename');
      final data = await rootBundle.load(asset);
      final bytes = data.buffer.asUint8List();
      await file.writeAsBytes(bytes, flush: true);
      completer.complete(file);
    } catch (e) {
      throw Exception('Error parsing asset file!');
    }

    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter PDF View',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: _themeMode,
      home: Scaffold(
        appBar: AppBar(
          title: const Text('flutter_pdfview example'),
          actions: <Widget>[
            IconButton(
              tooltip: 'Theme: ${_themeMode.name}',
              icon: Icon(_themeModeIcon),
              onPressed: _toggleThemeMode,
            ),
          ],
        ),
        body: Center(
          child: Builder(
            builder: (BuildContext context) {
              return ListView(
                padding: const EdgeInsets.symmetric(vertical: 16),
                children: <Widget>[
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                    child: Text(
                      'Demos for layout, password unlock, and the iOS text layer '
                      '(search / selection / copy). See example/README.md.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  TextButton(
                    child: const Text('Document sources (asset, URL, bytes)'),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (context) => const SourcesScreen()),
                      );
                    },
                  ),
                  TextButton(
                    child: const Text('Open PDF'),
                    onPressed: () {
                      if (pathPDF.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (context) => PDFScreen(path: pathPDF)),
                        );
                      }
                    },
                  ),
                  TextButton(
                    child: const Text('Open Landscape PDF'),
                    onPressed: () {
                      if (landscapePathPdf.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => PDFScreen(path: landscapePathPdf),
                          ),
                        );
                      }
                    },
                  ),
                  TextButton(
                    child: const Text('Remote PDF'),
                    onPressed: () {
                      if (remotePDFpath.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (context) => PDFScreen(path: remotePDFpath)),
                        );
                      }
                    },
                  ),
                  TextButton(
                    child: const Text('Open PDF (iPad Safe Mode)'),
                    onPressed: () {
                      if (pathPDF.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => PDFScreen(path: pathPDF, isIPadSafe: true),
                          ),
                        );
                      }
                    },
                  ),
                  TextButton(
                    child: const Text('Open Password Protected PDF'),
                    onPressed: () {
                      if (protectedPathPDF.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => PDFScreen(path: protectedPathPDF),
                          ),
                        );
                      }
                    },
                  ),
                  TextButton(
                    child: const Text('Search Text in PDF (text layer)'),
                    onPressed: () {
                      if (textPathPDF.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => TextSearchScreen(path: textPathPDF),
                          ),
                        );
                      }
                    },
                  ),
                  TextButton(
                    child: const Text('Open Corrupted PDF'),
                    onPressed: () {
                      if (pathPDF.isNotEmpty) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => PDFScreen(path: corruptedPathPDF),
                          ),
                        );
                      }
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Opens one document through each [PdfSource]: no copying to a file first.
class SourcesScreen extends StatefulWidget {
  /// Creates the document-sources demo.
  const SourcesScreen({super.key});

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  static final Map<String, PdfSource> _sources = <String, PdfSource>{
    'Asset': const PdfSource.asset('assets/demo-text.pdf'),
    'URL': PdfSource.network(
      Uri.parse('https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf'),
    ),
  };

  String _selected = 'Asset';
  PdfSource? _bytes;
  String? _status;

  Future<void> _selectBytes() async {
    // Bytes from anywhere: a database, an encrypted store, an API response.
    final ByteData data = await rootBundle.load('assets/demo-text.pdf');
    setState(() {
      _bytes = PdfSource.bytes(data.buffer.asUint8List());
      _selected = 'Bytes';
      _status = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final PdfSource? source = _selected == 'Bytes' ? _bytes : _sources[_selected];
    return Scaffold(
      appBar: AppBar(title: const Text('Document sources')),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 8,
              children: <Widget>[
                for (final String name in _sources.keys)
                  ChoiceChip(
                    label: Text(name),
                    selected: _selected == name,
                    onSelected: (_) => setState(() {
                      _selected = name;
                      _status = null;
                    }),
                  ),
                ChoiceChip(
                  label: const Text('Bytes'),
                  selected: _selected == 'Bytes',
                  onSelected: (_) => _selectBytes(),
                ),
              ],
            ),
          ),
          if (_status != null) Padding(padding: const EdgeInsets.all(8), child: Text(_status!)),
          Expanded(
            child: source == null
                ? const SizedBox.shrink()
                : PDFView(
                    // Changing the source loads the new document in place.
                    source: source,
                    placeholder: const Center(child: CircularProgressIndicator()),
                    onRender: (int? pages) => setState(() => _status = '$_selected: $pages pages'),
                    onError: (dynamic error) => setState(() => _status = 'Error: $error'),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Find-in-document demo (#137), plus the copy/selection switches from #108.
///
/// Shows the shape apps are expected to use: ask
/// [PDFViewController.isTextLayerSupported] first and only offer search where it
/// exists, because the text methods throw [UnsupportedError] elsewhere rather
/// than pretending the document has no matches.
class TextSearchScreen extends StatefulWidget {
  /// Path of the document to display.
  const TextSearchScreen({super.key, required this.path});

  /// Path of the document to display.
  final String path;

  @override
  State<TextSearchScreen> createState() => _TextSearchScreenState();
}

class _TextSearchScreenState extends State<TextSearchScreen> {
  final TextEditingController _query = TextEditingController(text: 'searchable');
  PDFViewController? _controller;
  bool? _textLayerSupported;
  int _current = -1;
  int _total = 0;
  String? _selection;
  bool _allowSelection = true;
  bool _allowCopy = true;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final PDFViewController? controller = _controller;
    if (controller == null) return;
    setState(() => _error = null);
    try {
      final List<PdfTextMatch> matches = await controller.searchText(_query.text);
      if (!mounted) return;
      setState(() {
        _total = matches.length;
        _current = matches.isEmpty ? -1 : 0;
      });
    } on UnsupportedError catch (e) {
      // Reached only if the UI ignored isTextLayerSupported.
      if (mounted) setState(() => _error = e.message?.toString());
    }
  }

  Future<void> _step({required bool forward}) async {
    final PDFViewController? controller = _controller;
    if (controller == null || _total == 0) return;
    final PdfTextMatch? match = forward
        ? await controller.nextMatch()
        : await controller.previousMatch();
    if (mounted && match != null) setState(() => _current = match.matchIndex);
  }

  @override
  Widget build(BuildContext context) {
    final bool supported = _textLayerSupported ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Text search')),
      body: Column(
        children: <Widget>[
          if (_textLayerSupported == false)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'This device has no text layer, so search and selection are '
                'unavailable. Android needs Android 15, or Android 11+ with the '
                'PDF system update; the PDFium engine has none.',
              ),
            ),
          if (_error != null)
            Padding(padding: const EdgeInsets.all(12), child: Text('Error: $_error')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _query,
                    enabled: supported,
                    decoration: const InputDecoration(labelText: 'Find in document'),
                    onSubmitted: (_) => _runSearch(),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: supported ? _runSearch : null,
                ),
                IconButton(
                  icon: const Icon(Icons.keyboard_arrow_up),
                  onPressed: supported && _total > 0 ? () => _step(forward: false) : null,
                ),
                IconButton(
                  icon: const Icon(Icons.keyboard_arrow_down),
                  onPressed: supported && _total > 0 ? () => _step(forward: true) : null,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: <Widget>[
                Text(_total == 0 ? 'No matches' : 'Match ${_current + 1} of $_total'),
                const Spacer(),
                if (_selection != null)
                  Flexible(child: Text('Selected: $_selection', overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
          Wrap(
            children: <Widget>[
              // Together these two are the #108 "stop text leaving the document"
              // configuration. Both push at runtime, without a remount.
              FilterChip(
                label: const Text('Allow selection'),
                selected: _allowSelection,
                onSelected: (bool v) => setState(() => _allowSelection = v),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('Allow copy'),
                selected: _allowCopy,
                onSelected: (bool v) => setState(() => _allowCopy = v),
              ),
            ],
          ),
          Expanded(
            child: PDFView(
              filePath: widget.path,
              enableTextSelection: _allowSelection,
              enableCopy: _allowCopy,
              onViewCreated: (PDFViewController controller) async {
                final bool supported = await controller.isTextLayerSupported();
                if (!mounted) return;
                setState(() {
                  _controller = controller;
                  _textLayerSupported = supported;
                });
              },
              onTextSelectionChanged: (String? text) {
                if (mounted) setState(() => _selection = text);
              },
              onSearchResultChanged: (int index, int total) {
                if (mounted) {
                  setState(() {
                    _current = index;
                    _total = total;
                  });
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen viewer that renders a single document with [PDFView].
class PDFScreen extends StatefulWidget {
  /// Path of the document to display.
  final String? path;

  /// Whether to use the conservative scroll configuration that behaves best on
  /// iPad.
  final bool isIPadSafe;

  /// Creates a viewer for the document at [path].
  const PDFScreen({super.key, this.path, this.isIPadSafe = false});

  @override
  State<PDFScreen> createState() => _PDFScreenState();
}

class _PDFScreenState extends State<PDFScreen> {
  final Completer<PDFViewController> _controller = Completer<PDFViewController>();
  int? _pages = 0;
  int? _currentPage = 0;
  bool _isReady = false;
  String _errorMessage = '';

  double _xOffset = 0.0;
  double _yOffset = 0.0;
  double _scale = 1.0;

  /// Guards against stacking dialogs: a rejected password reports again.
  bool _isPrompting = false;

  /// Asks for a password and hands it to the controller, which reopens the
  /// document in place.
  Future<void> _promptForPassword(PDFPasswordFailure failure) async {
    if (_isPrompting) {
      return;
    }
    _isPrompting = true;
    // The prompt replaces the error banner for this failure.
    setState(() {
      _errorMessage = '';
    });
    try {
      final PDFViewController controller = await _controller.future;
      if (!mounted) {
        return;
      }
      final String? password = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext context) => _PasswordDialog(failure: failure),
      );
      if (password == null || !mounted) {
        return;
      }
      final bool unlocked = await controller.unlock(password);
      debugPrint(unlocked ? 'document unlocked' : 'wrong password');
    } finally {
      _isPrompting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color surface = Theme.of(context).colorScheme.surface;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Document'),
        actions: <Widget>[IconButton(icon: const Icon(Icons.share), onPressed: () {})],
      ),
      body: Stack(
        children: <Widget>[
          PDFView(
            filePath: widget.path,
            enableSwipe: true,
            // iPad Safe Mode: Avoid conflicting scroll configurations
            swipeHorizontal: widget.isIPadSafe
                ? false
                : true, // Vertical scrolling is safer on iPad
            // Spacing only — does not affect fit/zoom (#150).
            autoSpacing: widget.isIPadSafe ? true : false,
            pageFling: widget.isIPadSafe ? false : true, // Disable page fling to avoid conflicts
            pageSnap: false, // Disable page snap for smoother scrolling
            showScrollIndicators: true,
            defaultPage: _currentPage!,
            fitPolicy: FitPolicy.BOTH,
            preventLinkNavigation: false, // if set to true the link is handled in flutter
            // Follows app Theme; page content + gutter update live without remount.
            colorMode: PdfColorMode.system,
            backgroundColor: surface,
            maxZoom: 4.0,
            minZoom: 1.0,
            onRender: (pages) {
              setState(() {
                _pages = pages;
                _isReady = true;
              });
            },
            onError: (error) {
              setState(() {
                _errorMessage = error.toString();
              });
              debugPrint(error.toString());
            },
            onPageError: (page, error) {
              setState(() {
                _errorMessage = '$page: ${error.toString()}';
              });
              debugPrint('$page: ${error.toString()}');
            },
            onPasswordRequired: _promptForPassword,
            onViewCreated: (PDFViewController pdfViewController) {
              _controller.complete(pdfViewController);
            },
            onLinkHandler: (String? uri) {
              debugPrint('goto uri: $uri');
            },
            onPageChanged: (int? page, int? total) {
              debugPrint('page change: ${(page ?? 0) + 1}/$total');
              setState(() {
                _currentPage = page;
              });
            },
            onLoadComplete: (int? pages) {
              final pagesText = '# of pages: $pages';
              final snackBar = SnackBar(content: Text(pagesText));
              ScaffoldMessenger.of(context).showSnackBar(snackBar);
              debugPrint(pagesText);
            },
            onDraw: (double pdfXOffset, double pdfYOffset, double pdfScale) {
              setState(() {
                _xOffset = pdfXOffset;
                _yOffset = pdfYOffset;
                _scale = pdfScale;
              });
              debugPrint('onDraw - x offset: $pdfXOffset, y offset: $pdfYOffset scale: $pdfScale');
            },
            // Prefer onTap over gestureRecognizers + TapGestureRecognizer (#133).
            onTap: () {
              debugPrint('PDFView onTap');
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('PDF tapped (onTap)')));
            },
          ),
          _errorMessage.isEmpty
              ? !_isReady
                    ? const Center(child: CircularProgressIndicator())
                    : Container()
              : Center(child: Text(_errorMessage)),
          Positioned(
            left: 10,
            top: 10,
            child: Container(
              color: Colors.orange,
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text('X Offset: ${_xOffset.toStringAsFixed(2)}'),
                  Text('Y Offset: ${_yOffset.toStringAsFixed(2)}'),
                  Text('Scale: ${_scale.toStringAsFixed(2)}'),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FutureBuilder<PDFViewController>(
        future: _controller.future,
        builder: (context, AsyncSnapshot<PDFViewController> snapshot) {
          final int? pages = _pages;
          if (snapshot.hasData && pages != null) {
            final int targetPage = pages ~/ 2;
            return FloatingActionButton.extended(
              label: Text('Go to $targetPage'),
              onPressed: () async {
                await snapshot.data!.setPage(targetPage, withAnimation: true);
              },
            );
          }

          return Container();
        },
      ),
    );
  }
}

/// Password prompt that owns its [TextEditingController], so the controller
/// is disposed only after the dialog route (and its exit animation) is gone.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.failure});

  final PDFPasswordFailure failure;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final TextEditingController _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Password required'),
      content: TextField(
        controller: _field,
        autofocus: true,
        obscureText: true,
        decoration: InputDecoration(
          labelText: 'Password',
          errorText: widget.failure == PDFPasswordFailure.incorrect
              ? 'That password did not open the document'
              : null,
        ),
        onSubmitted: (String value) => Navigator.pop(context, value),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, _field.text), child: const Text('Open')),
      ],
    );
  }
}
