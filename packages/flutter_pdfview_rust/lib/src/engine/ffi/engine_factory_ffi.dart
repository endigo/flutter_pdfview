import '../engine.dart';

/// Creates the engine for this platform. Cheap: loading happens on first open.
PdfEngine createPdfEngine() =>
    throw const PdfEngineException(PdfEngineError.unavailable, 'No PDF engine here.');
