import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import 'document/document_opener.dart';
import 'document/rust_pdf_document.dart';
import 'partial/downloading_document.dart';
import 'viewer/rust_pdf_view.dart';
import 'viewer/viewer_services.dart';

/// The Rust-engine implementation of [FlutterPdfViewPlatform].
class FlutterPdfViewRust extends FlutterPdfViewPlatform
    implements PdfPageWidgetsPlatform, PdfPartialDocumentPlatform {
  /// Creates the implementation; [services] replaces the engine in tests.
  FlutterPdfViewRust({@visibleForTesting this.services = const ViewerServices()});

  /// Registers this class as the platform implementation.
  ///
  /// The web registrant passes a `Registrar`; the desktop one passes nothing.
  static void registerWith([Object? registrar]) {
    FlutterPdfViewPlatform.instance = FlutterPdfViewRust();
  }

  /// The engine and other outside dependencies of the viewers.
  final ViewerServices services;

  @override
  Widget buildView({
    Key? key,
    required PdfViewCreationParams creationParams,
    required PdfViewCallbacks callbacks,
    required void Function(PdfViewPlatformController controller) onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    TextDirection layoutDirection = TextDirection.ltr,
  }) {
    return RustPdfView(
      key: key,
      creationParams: creationParams,
      callbacks: callbacks,
      onCreated: onPlatformViewCreated,
      gestureRecognizers: gestureRecognizers,
      layoutDirection: layoutDirection,
      services: services,
    );
  }

  @override
  Future<PdfPartialDocument?> openPartialDocument(PdfPartialFile file, {required int page}) async {
    try {
      return await DownloadingDocument.open(file, page: page, createEngine: services.createEngine);
    } on Object catch (_) {
      // A file that cannot be read in parts may well open once it is complete.
      return null;
    }
  }

  @override
  Future<bool> isDocumentSupported() async => true;

  @override
  Future<PdfPlatformDocument> openDocument(PdfDocumentParams params) async {
    final DocumentOpener opener = DocumentOpener(
      filePath: params.filePath,
      assetPath: params.assetPath,
      pdfData: params.pdfData,
      createEngine: services.createEngine,
    );
    return RustPdfDocument(await opener.open(await opener.read(), password: params.password));
  }
}
