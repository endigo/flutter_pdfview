/// A folder for saved documents. The web has none.
final class PdfFolder {
  PdfFolder._();

  /// Null: documents cannot be saved here.
  static Future<PdfFolder?> open(String name) async => null;

  /// The absolute path.
  String get path => throw UnsupportedError('No files');

  /// The contents of the index, or null if it is missing or damaged.
  Future<Object?> readIndex() => throw UnsupportedError('No files');

  /// Replaces the index.
  Future<void> writeIndex(Object index) => throw UnsupportedError('No files');

  /// Deletes every document whose file name is not in [names]. Returns the paths
  /// of those that it could not delete.
  Future<List<String>> keepOnly(Set<String> names) => throw UnsupportedError('No files');
}
