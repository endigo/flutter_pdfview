# Search a PDF on the web and desktop

`flutter_pdfview` includes this package on the web, macOS, Windows and Linux, so there is nothing
else to add. This app finds words in a document and moves between the matches.

Add this to your app's `pubspec.yaml`, with a PDF of your own as `assets/manual.pdf`:

```yaml
dependencies:
  flutter:
    sdk: flutter
  flutter_pdfview: ^2.7.0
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

void main() => runApp(const MaterialApp(home: SearchScreen()));

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  PDFViewController? _controller;
  bool _ready = false;
  String? _result;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          enabled: _ready,
          decoration: InputDecoration(hintText: 'Find in document', suffixText: _result),
          onSubmitted: (query) => _controller?.searchText(query),
        ),
        actions: [
          IconButton(
            tooltip: 'Previous match',
            icon: const Icon(Icons.keyboard_arrow_up),
            onPressed: () => _controller?.previousMatch(),
          ),
          IconButton(
            tooltip: 'Next match',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: () => _controller?.nextMatch(),
          ),
        ],
      ),
      body: PDFView(
        source: const PdfSource.asset('assets/manual.pdf'),
        onViewCreated: (controller) => _controller = controller,
        onRender: (_) => setState(() => _ready = true),
        onSearchResultChanged: (current, total) =>
            setState(() => _result = total == 0 ? 'Not found' : '${current + 1} of $total'),
        onError: (error) => debugPrint('PDF error: $error'),
      ),
    );
  }
}
```

More: the [documentation](https://endigo.github.io/flutter_pdfview/platforms/web-desktop/), the [example app in your browser](https://endigo.github.io/flutter_pdfview/demo/) and
[its source](https://github.com/endigo/flutter_pdfview/tree/main/packages/flutter_pdfview/example).
