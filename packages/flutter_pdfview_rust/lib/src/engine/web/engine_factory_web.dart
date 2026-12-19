import '../engine.dart';
import 'web_pdf_engine.dart';

/// Creates the engine for the web platform. Cheap: loading happens on first
/// [PdfEngine.open].
PdfEngine createPdfEngine() => WebPdfEngine();
