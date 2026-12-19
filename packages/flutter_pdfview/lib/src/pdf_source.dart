part of '../flutter_pdfview.dart';

/// Where a [PDFView] loads its document from.
///
/// ```dart
/// PDFView(source: PdfSource.asset('assets/manual.pdf'))
/// PDFView(source: PdfSource.file(file.path))
/// PDFView(source: PdfSource.network(Uri.parse('https://example.com/a.pdf')))
/// PDFView(source: PdfSource.bytes(bytes))
/// PDFView(source: PdfSource.uri(pickedUri)) // e.g. content:// on Android
/// ```
///
/// Prefer [PdfSource.asset], [PdfSource.file] or [PdfSource.uri] when you
/// can: the native viewer opens those itself. [PdfSource.bytes] copies the
/// whole document across the platform channel.
///
/// Sources compare by value, so rebuilding a [PDFView] with an equal source
/// keeps the document open; a different source loads the new document.
sealed class PdfSource {
  const PdfSource._();

  /// A file on disk, by its absolute path. Not available on the web.
  const factory PdfSource.file(String path) = FilePdfSource;

  /// A Flutter asset, by the key it is listed under in `pubspec.yaml`, such
  /// as `assets/manual.pdf` (or `packages/<package>/assets/manual.pdf` for an
  /// asset that a package bundles).
  ///
  /// The native viewer reads it from the app bundle, so its bytes never pass
  /// through Dart. iOS opens it in place; Android copies it to a private file
  /// once per view, because the renderer needs a seekable file.
  const factory PdfSource.asset(String name) = AssetPdfSource;

  /// The raw bytes of a document.
  const factory PdfSource.bytes(Uint8List data) = BytesPdfSource;

  /// A document by URI: `file:` on every platform but the web, and on Android also
  /// `content:`, as returned by the system file picker or a content provider.
  ///
  /// On the web, a `blob:` URL, such as `URL.createObjectURL` gives for a file
  /// from an `<input type="file">`.
  const factory PdfSource.uri(Uri uri) = UriPdfSource;

  /// A document downloaded over HTTP(S), with optional request [headers]
  /// (an `Authorization` header, for example).
  ///
  /// [PDFView] downloads it to a temporary file (on the web, to memory, if the
  /// server allows it through CORS) before creating the viewer, shows [PDFView.placeholder] meanwhile, and deletes the file when
  /// the view is disposed or its source changes. A failed download (network
  /// error or non-2xx status) is reported through [PDFView.onError].
  ///
  /// Nothing is cached between views. To keep documents for offline use or
  /// to show download progress, download them yourself and pass
  /// [PdfSource.file].
  const factory PdfSource.network(Uri url, {Map<String, String>? headers}) = NetworkPdfSource;
}

/// A document in a file on disk. See [PdfSource.file].
final class FilePdfSource extends PdfSource {
  /// Creates a source for the file at [path].
  const FilePdfSource(this.path) : super._();

  /// The absolute path of the file.
  final String path;

  @override
  bool operator ==(Object other) => other is FilePdfSource && other.path == path;

  @override
  int get hashCode => Object.hash(FilePdfSource, path);

  @override
  String toString() => 'PdfSource.file($path)';
}

/// A document bundled as a Flutter asset. See [PdfSource.asset].
final class AssetPdfSource extends PdfSource {
  /// Creates a source for the asset listed as [name].
  const AssetPdfSource(this.name) : super._();

  /// The asset key, as listed in `pubspec.yaml`.
  final String name;

  @override
  bool operator ==(Object other) => other is AssetPdfSource && other.name == name;

  @override
  int get hashCode => Object.hash(AssetPdfSource, name);

  @override
  String toString() => 'PdfSource.asset($name)';
}

/// A document held in memory. See [PdfSource.bytes].
final class BytesPdfSource extends PdfSource {
  /// Creates a source for the document in [data].
  const BytesPdfSource(this.data) : super._();

  /// The raw bytes of the document.
  final Uint8List data;

  /// Equal when the bytes are equal: an exact comparison that stops at the
  /// first difference, so rebuilding with a fresh copy of the same document
  /// does not reload it.
  @override
  bool operator ==(Object other) {
    if (other is! BytesPdfSource) {
      return false;
    }
    final Uint8List a = data;
    final Uint8List b = other.data;
    if (identical(a, b)) {
      return true;
    }
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  // Length only: hashing every byte would cost as much as comparing them.
  @override
  int get hashCode => Object.hash(BytesPdfSource, data.length);

  @override
  String toString() => 'PdfSource.bytes(${data.length} bytes)';
}

/// A document identified by a URI. See [PdfSource.uri].
final class UriPdfSource extends PdfSource {
  /// Creates a source for the document at [uri].
  const UriPdfSource(this.uri) : super._();

  /// The document's URI.
  final Uri uri;

  @override
  bool operator ==(Object other) => other is UriPdfSource && other.uri == uri;

  @override
  int get hashCode => Object.hash(UriPdfSource, uri);

  @override
  String toString() => 'PdfSource.uri($uri)';
}

/// A document downloaded over HTTP(S). See [PdfSource.network].
final class NetworkPdfSource extends PdfSource {
  /// Creates a source that downloads [url], sending [headers].
  const NetworkPdfSource(this.url, {this.headers}) : super._();

  /// The document's URL.
  final Uri url;

  /// Extra request headers, such as `Authorization`.
  final Map<String, String>? headers;

  @override
  bool operator ==(Object other) =>
      other is NetworkPdfSource && other.url == url && mapEquals(other.headers, headers);

  @override
  int get hashCode => Object.hash(
    NetworkPdfSource,
    url,
    headers == null
        ? null
        : Object.hashAllUnordered(
            headers!.entries.map((MapEntry<String, String> e) => Object.hash(e.key, e.value)),
          ),
  );

  @override
  String toString() => 'PdfSource.network($url)';
}
