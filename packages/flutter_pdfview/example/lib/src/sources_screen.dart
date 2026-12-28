import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:path_provider/path_provider.dart';

import 'demo_documents.dart';
import 'reader_screen.dart';
import 'widgets.dart';

/// Every way to hand `PDFView` a document, each with the code that does it.
class SourcesScreen extends StatefulWidget {
  const SourcesScreen({super.key});

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  late final TextEditingController _url = TextEditingController(text: DemoDocuments.remoteUrl);

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _open(String title, PdfSource source) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (BuildContext context) => ReaderScreen(title: title, source: source),
      ),
    );
  }

  /// The save in progress or done, shared by every caller so that opening
  /// File and URI in quick succession copies the guide once.
  Future<File>? _saving;

  /// Copies the guide into the app's documents folder, as a downloaded or
  /// saved file would be. Concurrent calls share one copy; a failed copy is
  /// forgotten, so the next call tries again.
  Future<File> _savedFile() {
    return _saving ??= _saveGuide().catchError((Object error, StackTrace stack) {
      _saving = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  /// Writes to a temporary file and renames it, so an interrupted copy never
  /// leaves a partial PDF that later calls would reuse. Each save stages in
  /// its own temporary directory: a save started by an earlier visit to this
  /// screen may still be running, and the atomic rename lets either one
  /// finish last.
  Future<File> _saveGuide() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    final File file = File('${dir.path}/saved-guide.pdf');
    if (await file.exists()) {
      return file;
    }
    final Directory staging = await dir.createTemp('saved-guide-');
    try {
      final ByteData data = await rootBundle.load(DemoDocuments.guide.asset);
      final File partial = File('${staging.path}/saved-guide.pdf');
      await partial.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return await partial.rename(file.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  /// Prepares a source, then opens it, unless the screen has gone away
  /// meanwhile. A failure shows a message instead of being lost.
  Future<void> _prepareAndOpen(String title, Future<PdfSource> Function() prepare) async {
    final PdfSource source;
    try {
      source = await prepare();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not prepare the document: $error')));
      }
      return;
    }
    if (mounted) {
      _open(title, source);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Open from anywhere')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Pass any PdfSource as PDFView.source. Assets, files and URIs open natively; '
              'nothing is copied through Dart.',
            ),
          ),
          SourceCard(
            icon: Icons.inventory_2_outlined,
            title: 'Asset',
            description:
                'A PDF bundled with the app and listed under flutter: assets: in pubspec.yaml.',
            code: "PDFView(source: PdfSource.asset('assets/demo.pdf'))",
            onOpen: () => _open('Asset', DemoDocuments.guide.source),
          ),
          SourceCard(
            icon: Icons.cloud_download_outlined,
            title: 'URL',
            description:
                'Saved on the device, so it opens offline next time. With the Rust engine, a large '
                'one shows pages while it downloads. Failures arrive in onError.',
            code:
                'PDFView(\n'
                '  source: PdfSource.network(\n'
                "    Uri.parse('https://…/file.pdf'),\n"
                '    cache: PdfDownloadCache.persistent(),\n'
                '    progressive: true,\n'
                "    headers: {'Authorization': 'Bearer \$token'},\n"
                '  ),\n'
                '  placeholder: const CircularProgressIndicator(),\n'
                ')',
            extra: TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'URL', isDense: true),
            ),
            onOpen: () {
              final Uri? url = Uri.tryParse(_url.text.trim());
              if (url == null || !url.hasScheme) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Enter a full https:// URL.')));
                return;
              }
              _open(
                'URL',
                PdfSource.network(url, cache: PdfDownloadCache.persistent(), progressive: true),
              );
            },
          ),
          // A browser app has no file paths to open.
          if (!kIsWeb) ...<Widget>[
            SourceCard(
              icon: Icons.description_outlined,
              title: 'File',
              description: 'A file your app downloaded or saved, by its path.',
              code: 'PDFView(source: PdfSource.file(file.path))',
              onOpen: () =>
                  _prepareAndOpen('File', () async => PdfSource.file((await _savedFile()).path)),
            ),
            SourceCard(
              icon: Icons.insert_link,
              title: 'URI',
              description:
                  'file: URIs everywhere, and content: URIs on Android: what the system '
                  'file picker and other apps hand you.',
              code: 'PDFView(source: PdfSource.uri(pickedUri))',
              onOpen: () =>
                  _prepareAndOpen('URI', () async => PdfSource.uri((await _savedFile()).uri)),
            ),
          ],
          SourceCard(
            icon: Icons.memory,
            title: 'Bytes',
            description:
                'A document already in memory: from a database, an API or decryption. '
                'Prefer the sources above for large files.',
            code: 'PDFView(source: PdfSource.bytes(bytes))',
            onOpen: () => _prepareAndOpen('Bytes', () async {
              final ByteData data = await rootBundle.load(DemoDocuments.guide.asset);
              return PdfSource.bytes(data.buffer.asUint8List());
            }),
          ),
        ],
      ),
    );
  }
}
