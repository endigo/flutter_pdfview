import 'dart:io';

import 'package:flutter/material.dart';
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

  /// Copies the guide into the app's documents folder, as a downloaded or
  /// saved file would be.
  Future<File> _savedFile() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    final File file = File('${dir.path}/saved-guide.pdf');
    if (!await file.exists()) {
      final ByteData data = await rootBundle.load(DemoDocuments.guide.asset);
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
    return file;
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
                'Downloaded to a temporary file first. Add headers for authenticated '
                'downloads; failures arrive in onError.',
            code:
                'PDFView(\n'
                '  source: PdfSource.network(\n'
                "    Uri.parse('https://…/file.pdf'),\n"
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
              _open('URL', PdfSource.network(url));
            },
          ),
          SourceCard(
            icon: Icons.description_outlined,
            title: 'File',
            description: 'A file your app downloaded or saved, by its path.',
            code: 'PDFView(source: PdfSource.file(file.path))',
            onOpen: () async {
              final File file = await _savedFile();
              _open('File', PdfSource.file(file.path));
            },
          ),
          SourceCard(
            icon: Icons.insert_link,
            title: 'URI',
            description:
                'file: URIs everywhere, and content: URIs on Android: what the system '
                'file picker and other apps hand you.',
            code: 'PDFView(source: PdfSource.uri(pickedUri))',
            onOpen: () async {
              final File file = await _savedFile();
              _open('URI', PdfSource.uri(file.uri));
            },
          ),
          SourceCard(
            icon: Icons.memory,
            title: 'Bytes',
            description:
                'A document already in memory: from a database, an API or decryption. '
                'Prefer the sources above for large files.',
            code: 'PDFView(source: PdfSource.bytes(bytes))',
            onOpen: () async {
              final ByteData data = await rootBundle.load(DemoDocuments.guide.asset);
              _open('Bytes', PdfSource.bytes(data.buffer.asUint8List()));
            },
          ),
        ],
      ),
    );
  }
}
