import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

/// The Rust-engine implementation of [FlutterPdfViewPlatform].
class FlutterPdfViewRust extends FlutterPdfViewPlatform {
  /// Registers this class as the platform implementation.
  ///
  /// The web registrant passes a `Registrar`; the desktop one passes nothing.
  static void registerWith([Object? registrar]) {
    FlutterPdfViewPlatform.instance = FlutterPdfViewRust();
  }
}
