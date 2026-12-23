# Swipe through pages and open the contents on Android

Adding this package replaces the default Android engine; your Dart code stays the same. This app
uses two things the default engine does not have: horizontal paging and the document's contents.

Add this to your app's `pubspec.yaml`, with a PDF of your own as `assets/manual.pdf`:

```yaml
dependencies:
  flutter:
    sdk: flutter
  flutter_pdfview: ^2.7.0
  flutter_pdfview_android_rust: ^0.1.3
  material_ui: ^1.0.0

flutter:
  uses-material-design: true
  assets:
    - assets/manual.pdf
```

Then replace `lib/main.dart`:

```dart
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const MaterialApp(home: BookScreen()));

class BookScreen extends StatefulWidget {
  const BookScreen({super.key});

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  PDFViewController? _controller;
  List<PdfOutlineEntry> _contents = const [];

  Future<void> _readContents(int? pages) async {
    final contents = await _controller?.getOutline();
    if (mounted && contents != null) setState(() => _contents = contents);
  }

  Iterable<Widget> _tiles(List<PdfOutlineEntry> entries, [int depth = 0]) sync* {
    for (final entry in entries) {
      final page = entry.pageIndex;
      yield ListTile(
        contentPadding: EdgeInsets.only(left: 16 + 16.0 * depth, right: 16),
        title: Text(entry.title),
        onTap: page == null
            ? null
            : () {
                Navigator.pop(context);
                _controller?.setPage(page);
              },
      );
      yield* _tiles(entry.children, depth + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Book')),
      drawer: Drawer(child: ListView(children: [..._tiles(_contents)])),
      body: PDFView(
        source: const PdfSource.asset('assets/manual.pdf'),
        swipeHorizontal: true,
        fitPolicy: FitPolicy.BOTH,
        onViewCreated: (controller) => _controller = controller,
        onRender: _readContents,
        onError: (error) => debugPrint('PDF error: $error'),
      ),
    );
  }
}
```

More: the [documentation](https://endigo.github.io/flutter_pdfview/platforms/android/), the [example app in your browser](https://endigo.github.io/flutter_pdfview/demo/) and
[its source](https://github.com/endigo/flutter_pdfview/tree/main/packages/flutter_pdfview/example).
