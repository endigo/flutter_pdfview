import '../engine.dart';
import 'web_pdf_engine.dart';

/// Shared by every view: each engine keeps a worker and its own copy of the
/// WebAssembly module.
final PdfEngine _engine = WebPdfEngine();

/// Returns the engine for the web. Cheap: loading happens on first
/// [PdfEngine.open].
PdfEngine createPdfEngine() => _engine;
