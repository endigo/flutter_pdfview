# Put a color filter on a PDF on iOS

Adding this package replaces PDFKit; your Dart code stays the same. The document becomes a Flutter
widget, so effects such as `ColorFiltered` work on it. They do not with PDFKit.

Add this to your app's `pubspec.yaml`, with a PDF of your own as `assets/manual.pdf`:

```yaml
dependencies:
  flutter:
    sdk: flutter
  flutter_pdfview: ^2.7.0
  flutter_pdfview_ios_rust: ^0.1.0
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

void main() => runApp(const MaterialApp(home: FilterScreen()));

class FilterScreen extends StatefulWidget {
  const FilterScreen({super.key});

  @override
  State<FilterScreen> createState() => _FilterScreenState();
}

class _FilterScreenState extends State<FilterScreen> {
  bool _tinted = true;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Manual'),
        actions: [Switch(value: _tinted, onChanged: (value) => setState(() => _tinted = value))],
      ),
      body: ColorFiltered(
        colorFilter: ColorFilter.mode(
          _tinted ? Colors.amber.shade100 : Colors.white,
          BlendMode.modulate,
        ),
        child: PDFView(
          source: const PdfSource.asset('assets/manual.pdf'),
          onError: (error) => debugPrint('PDF error: $error'),
        ),
      ),
    );
  }
}
```

More: the [documentation](https://endigo.github.io/flutter_pdfview/platforms/ios/), the [example app in your browser](https://endigo.github.io/flutter_pdfview/demo/) and
[its source](https://github.com/endigo/flutter_pdfview/tree/main/packages/flutter_pdfview/example).
