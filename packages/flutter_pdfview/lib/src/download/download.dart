/// Downloads a document to a temporary file. Internal to `flutter_pdfview`.
///
/// Its own library (not a `part`) so the `dart:io` implementation can be
/// swapped for a stub where `dart:io` is unavailable.
library;

export 'download_stub.dart' if (dart.library.io) 'download_io.dart';
