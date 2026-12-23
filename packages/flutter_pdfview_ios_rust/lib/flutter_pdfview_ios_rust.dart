/// Opt-in iOS implementation of `flutter_pdfview` drawn by a Rust engine.
///
/// This package has no API of its own. Adding it to an app's `dependencies`
/// replaces PDFKit; keep using `package:flutter_pdfview/flutter_pdfview.dart`
/// as before.
library;

import 'package:flutter_pdfview_rust/flutter_pdfview_rust.dart';

/// Registers the viewer of `flutter_pdfview_rust` on iOS.
abstract final class FlutterPdfViewIosRust {
  /// Called by Flutter when the app starts.
  static void registerWith() => FlutterPdfViewRust.registerWith();
}
