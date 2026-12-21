part of '../flutter_pdfview.dart';

/// Reading position, personal bookmarks and display choices for one document.
///
/// Save [toMap] under an app-defined document ID and restore with [fromMap]
/// before creating [PDFView]. No PDF bytes, URLs or passwords are stored.
@immutable
final class PdfReadingState {
  /// Pages are zero-based, like [PDFView.defaultPage].
  PdfReadingState({
    this.page = 0,
    Iterable<int> bookmarks = const <int>[],
    this.preferences = const PdfReaderPreferences(),
  }) : bookmarks = Set<int>.unmodifiable(bookmarks.where((int index) => index >= 0)) {
    if (page < 0) throw RangeError.value(page, 'page');
  }

  /// Restores saved data, ignoring invalid fields and unknown enum values.
  factory PdfReadingState.fromMap(Map<String, Object?> data) {
    final Object? page = data['page'];
    final Object? marks = data['bookmarks'];
    return PdfReadingState(
      page: page is int && page >= 0 ? page : 0,
      bookmarks: marks is List ? marks.whereType<int>() : const <int>[],
      preferences: PdfReaderPreferences.fromMap(data),
    );
  }

  /// Last visited page to pass to [PDFView.defaultPage].
  final int page;

  /// Pages saved by the reader, independent of the document's outline.
  final Set<int> bookmarks;

  /// The reader's display choices for this document.
  final PdfReaderPreferences preferences;

  /// The fraction reached, counting the current page. Zero for an unknown count.
  double progress(int pageCount) => pageCount <= 0 ? 0 : ((page + 1) / pageCount).clamp(0.0, 1.0);

  /// Adds or removes the bookmark on [index] (by default the current page).
  PdfReadingState toggleBookmark([int? index]) {
    final int target = index ?? page;
    if (target < 0) throw RangeError.value(target, 'index');
    final Set<int> marks = bookmarks.toSet();
    if (!marks.remove(target)) marks.add(target);
    return PdfReadingState(page: page, bookmarks: marks, preferences: preferences);
  }

  /// Updates the current page or display choices, keeping bookmarks.
  PdfReadingState copyWith({int? page, PdfReaderPreferences? preferences}) => PdfReadingState(
    page: page ?? this.page,
    bookmarks: bookmarks,
    preferences: preferences ?? this.preferences,
  );

  /// A JSON-compatible record for the app's chosen store.
  Map<String, Object> toMap() => <String, Object>{
    'page': page,
    'bookmarks': bookmarks.toList()..sort(),
    ...preferences.toMap(),
  };
}

/// Display options that can be remembered across sessions.
@immutable
class PdfReaderPreferences {
  /// Starts with the same defaults as [PDFView].
  const PdfReaderPreferences({
    this.pageMode = PdfPageMode.single,
    this.horizontal = false,
    this.rtl = false,
    this.fitPolicy = FitPolicy.WIDTH,
    this.colorMode = PdfColorMode.system,
  });

  /// Restores the values saved by [toMap].
  factory PdfReaderPreferences.fromMap(Map<String, Object?> data) {
    T read<T extends Enum>(String key, List<T> values, T fallback) =>
        values.firstWhere((T value) => value.name == data[key], orElse: () => fallback);
    return PdfReaderPreferences(
      pageMode: read('pageMode', PdfPageMode.values, PdfPageMode.single),
      horizontal: data['horizontal'] == true,
      rtl: data['rtl'] == true,
      fitPolicy: read('fitPolicy', FitPolicy.values, FitPolicy.WIDTH),
      colorMode: read('colorMode', PdfColorMode.values, PdfColorMode.system),
    );
  }

  /// The layout for [PDFView.pageMode].
  final PdfPageMode pageMode;

  /// Whether to enable [PDFView.swipeHorizontal].
  final bool horizontal;

  /// Whether to enable [PDFView.rtl].
  final bool rtl;

  /// How to fit the page into the viewer.
  final FitPolicy fitPolicy;

  /// The color treatment for the pages.
  final PdfColorMode colorMode;

  /// A JSON-compatible record that can also be shared across documents.
  Map<String, Object> toMap() => <String, Object>{
    'pageMode': pageMode.name,
    'horizontal': horizontal,
    'rtl': rtl,
    'fitPolicy': fitPolicy.name,
    'colorMode': colorMode.name,
  };

  /// Retains options that are not specified.
  PdfReaderPreferences copyWith({
    PdfPageMode? pageMode,
    bool? horizontal,
    bool? rtl,
    FitPolicy? fitPolicy,
    PdfColorMode? colorMode,
  }) => PdfReaderPreferences(
    pageMode: pageMode ?? this.pageMode,
    horizontal: horizontal ?? this.horizontal,
    rtl: rtl ?? this.rtl,
    fitPolicy: fitPolicy ?? this.fitPolicy,
    colorMode: colorMode ?? this.colorMode,
  );
}
