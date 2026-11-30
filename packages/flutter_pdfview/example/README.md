# flutter_pdfview showcase

The example app for [`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview): a
complete reader, every way to open a document, the text layer, passwords, and a
playground with every option and callback. Each screen is self-contained and
written to be copied into an app.

## Run

From the repository root (a pub workspace):

```bash
flutter pub get
cd packages/flutter_pdfview/example
flutter run
```

## What's inside

| Screen | File | Shows |
|---|---|---|
| **Reader** | `lib/src/reader_screen.dart` | A full reader: page slider, go to page, zoom buttons, light/dark/system pages, fit width/height/page, find in document with match navigation, screenshots, tap to hide the controls, an error state and a password prompt with retry |
| **Open from anywhere** | `lib/src/sources_screen.dart` | `PdfSource.asset`, `.network` (any URL you paste), `.file`, `.uri` and `.bytes`, each with the code to copy |
| **Searchable text** | Reader + `assets/demo-text.pdf` | Search, selection, and the copy controls. Search is offered only where `isTextLayerSupported()` is `true` |
| **Password-protected** | Reader + `assets/demo-protected.pdf` | `onPasswordRequired`, `unlock()`, retrying a wrong password. The demo password is `hunter2` |
| **Document with links** | Reader + `assets/demo-link.pdf` | Links opening in the browser |
| **Landscape pages** | Reader + `assets/demo-landscape.pdf` | The fit modes on wide pages |
| **Broken file** | Reader + `assets/corrupted.pdf` | `onError` and an error screen instead of a blank view |
| **Playground** | `lib/src/playground_screen.dart` | Every `PDFView` option as a live control, grouped into "live" and "on creation", with a counter showing when the native view is recreated; a log of every callback; and the `PDFView(...)` code for the current settings |

### Patterns worth copying

- **Gate text features on support.** The reader calls
  `controller.isTextLayerSupported()` in `onViewCreated` and only enables search
  when it returns `true`. Search methods throw `UnsupportedError` where there is
  no text layer.
- **Keep the PDF view's size stable.** Controls fade over the page instead of
  resizing it, so the native view never has to re-fit while reading.
- **Recreate the view for creation-time options.** `fitPolicy` (and spacing,
  horizontal paging, scroll indicators) apply when the native view is created,
  so the reader puts them in the `PDFView`'s `key`.

## Tests

```bash
cd packages/flutter_pdfview/example

# Widget tests for the screens, with the native viewer mocked
flutter test

# The real native viewers, end to end (needs a device or emulator)
flutter test integration_test/sources_test.dart
flutter test integration_test/password_test.dart
flutter test integration_test/text_layer_test.dart
```

Fixtures:

- `assets/demo-protected.pdf`: built with `scripts/make_protected_pdf.py`
- `assets/demo-text.pdf`: built with `scripts/make_text_pdf.py` (known pages and words)
