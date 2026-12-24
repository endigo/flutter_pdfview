/// A folder for documents that stay on the device between runs of the app.
/// Internal to `flutter_pdfview`.
library;

export 'folder_stub.dart' if (dart.library.io) 'folder_io.dart';
