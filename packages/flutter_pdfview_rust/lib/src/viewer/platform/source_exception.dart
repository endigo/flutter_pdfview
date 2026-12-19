/// A document could not be read before the engine saw it.
class PdfSourceException implements Exception {
  /// Creates an exception with a [message] to report through `onError`.
  const PdfSourceException(this.message);

  /// What went wrong, for the app's developer.
  final String message;

  @override
  String toString() => message;
}
