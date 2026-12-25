# Page sideways and ask for a password on Android

> This package is deprecated. The same code works with
> [`flutter_pdfview_android_rust`](https://pub.dev/packages/flutter_pdfview_android_rust).

Adding this package replaces the default Android engine; your Dart code stays the same. This app
shows one page at a time, and asks for a password if the document needs one.

Add this to your app's `pubspec.yaml`, with a PDF of your own as `assets/manual.pdf`:

```yaml
dependencies:
  flutter:
    sdk: flutter
  flutter_pdfview: ^2.7.0
  flutter_pdfview_android_pdfium: ^1.2.0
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

void main() => runApp(const MaterialApp(home: StatementScreen()));

class StatementScreen extends StatefulWidget {
  const StatementScreen({super.key});

  @override
  State<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends State<StatementScreen> {
  PDFViewController? _controller;
  PDFPasswordFailure? _locked;
  String _title = 'Statement';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: Column(
        children: [
          if (_locked != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'Password',
                  errorText: _locked == PDFPasswordFailure.incorrect ? 'Wrong password' : null,
                ),
                onSubmitted: (password) => _controller?.unlock(password),
              ),
            ),
          Expanded(
            child: PDFView(
              source: const PdfSource.asset('assets/manual.pdf'),
              swipeHorizontal: true,
              fitPolicy: FitPolicy.BOTH,
              onViewCreated: (controller) => _controller = controller,
              onPasswordRequired: (failure) => setState(() => _locked = failure),
              onRender: (_) => setState(() => _locked = null),
              onPageChanged: (page, total) =>
                  setState(() => _title = 'Page ${(page ?? 0) + 1} of $total'),
              onError: (error) => debugPrint('PDF error: $error'),
            ),
          ),
        ],
      ),
    );
  }
}
```

More: the [documentation](https://endigo.github.io/flutter_pdfview/platforms/android/), the [example app in your browser](https://endigo.github.io/flutter_pdfview/demo/) and
[its source](https://github.com/endigo/flutter_pdfview/tree/main/packages/flutter_pdfview/example).
