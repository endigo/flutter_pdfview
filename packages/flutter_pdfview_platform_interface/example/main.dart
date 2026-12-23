import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// The smallest implementation of `flutter_pdfview` for a new platform.
///
/// It shows which document it was asked for. A real one draws it, then passes its
/// [PdfViewPlatformController] to `onPlatformViewCreated`.
class MinimalPdfView extends FlutterPdfViewPlatform {
  /// Flutter calls this when the app starts, if the package's pubspec.yaml names this class as the
  /// `dartPluginClass` of the platform.
  static void registerWith() => FlutterPdfViewPlatform.instance = MinimalPdfView();

  @override
  Widget buildView({
    Key? key,
    required PdfViewCreationParams creationParams,
    required PdfViewCallbacks callbacks,
    required void Function(PdfViewPlatformController controller) onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    TextDirection layoutDirection = TextDirection.ltr,
  }) {
    final String document =
        creationParams.assetPath ?? creationParams.filePath ?? 'a document in memory';
    return Center(
      key: key,
      child: Text('Asked to show $document', textDirection: layoutDirection),
    );
  }
}

void main() {
  MinimalPdfView.registerWith();
  runApp(
    // Apps use the PDFView widget of flutter_pdfview, which makes this call.
    FlutterPdfViewPlatform.instance.buildView(
      creationParams: PdfViewCreationParams(
        assetPath: 'assets/manual.pdf',
        settings: PdfViewSettings(),
      ),
      callbacks: const PdfViewCallbacks(),
      onPlatformViewCreated: (PdfViewPlatformController controller) {},
    ),
  );
}
