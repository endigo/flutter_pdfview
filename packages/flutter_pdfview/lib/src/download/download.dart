/// Downloads a document to a temporary file, or to a `blob:` URL on the web.
/// Internal to `flutter_pdfview`.
///
/// Its own library (not a `part`) so each platform gets the implementation it
/// can compile.
library;

export 'download_stub.dart'
    if (dart.library.io) 'download_io.dart'
    if (dart.library.js_interop) 'download_web.dart';
