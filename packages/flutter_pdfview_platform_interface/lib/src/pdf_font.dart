import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'font_download_io.dart' if (dart.library.js_interop) 'font_download_web.dart';

/// The writing systems that a [PdfFont] can be for.
enum PdfScript {
  /// Letters that the 14 standard PDF fonts lack, such as the Vietnamese ones.
  latin,

  /// Greek.
  greek,

  /// Cyrillic, as in Russian and Mongolian.
  cyrillic,

  /// Hebrew.
  hebrew,

  /// Arabic, as in Arabic, Persian and Urdu.
  arabic,

  /// Thai.
  thai,

  /// Devanagari, as in Hindi, Marathi and Nepali.
  devanagari,

  /// Simplified Chinese.
  simplifiedChinese,

  /// Traditional Chinese.
  traditionalChinese,

  /// Japanese.
  japanese,

  /// Korean.
  korean,

  /// Symbols and all other writing systems, without joining or reordering letters.
  other,
}

/// A TrueType or OpenType font for text that a PDF has no font for.
///
/// See [PdfFonts.register].
@immutable
final class PdfFont {
  /// A font whose file [load] returns, for example from a cache of the app.
  PdfFont(Future<Uint8List> Function() load, {required Set<PdfScript> scripts})
    : this._(load, load, scripts);

  /// A font among the assets of the app, or of [package].
  PdfFont.asset(
    String name, {
    required Set<PdfScript> scripts,
    String? package,
    AssetBundle? bundle,
  }) : this._asset(package == null ? name : 'packages/$package/$name', bundle, scripts);

  PdfFont._asset(String key, AssetBundle? bundle, Set<PdfScript> scripts)
    : this._((bundle, key), () async {
        final ByteData data = await (bundle ?? rootBundle).load(key);
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      }, scripts);

  /// A font to download from [url] when a document needs it.
  ///
  /// On the web, the server must allow the origin of the app (CORS). The browser
  /// can cache the file, while other platforms download it once per run.
  PdfFont.network(Uri url, {required Set<PdfScript> scripts, Map<String, String>? headers})
    : this._(
        (url, headers?.toString()),
        () => downloadFont(url, headers, maxBytes: 64 << 20, limit: const Duration(minutes: 5)),
        scripts,
      );

  PdfFont._(this._source, this.load, Set<PdfScript> scripts)
    : scripts = Set<PdfScript>.unmodifiable(scripts) {
    if (scripts.isEmpty) throw ArgumentError.value(scripts, 'scripts', 'must not be empty');
  }

  /// What makes two fonts the same.
  final Object _source;

  /// Reads the file. Called when a document needs the font.
  final Future<Uint8List> Function() load;

  /// The writing systems to use the font for.
  final Set<PdfScript> scripts;

  @override
  bool operator ==(Object other) =>
      other is PdfFont && other._source == _source && setEquals(other.scripts, scripts);

  @override
  int get hashCode => Object.hash(_source, Object.hashAllUnordered(scripts));

  @override
  String toString() => switch (_source) {
    (_, final String asset) when _source is (AssetBundle?, String) => 'PdfFont.asset($asset)',
    (final Uri url, _) => 'PdfFont.network($url)',
    _ => 'PdfFont(${scripts.map((PdfScript script) => script.name).join(', ')})',
  };
}

/// The fonts that the app supplies for text that neither a PDF nor the device has
/// a font for.
///
/// The Rust engine uses them. That matters most on the web, which has no system
/// fonts: Chinese, Japanese and Korean text without an embedded font stays blank
/// there, and form fields show boxes for letters outside Western Europe.
///
/// ```dart
/// void main() {
///   PdfFonts.register(
///     PdfFont.asset('assets/NotoSansThai-Regular.ttf', scripts: {PdfScript.thai}),
///   );
///   runApp(const MyApp());
/// }
/// ```
abstract final class PdfFonts {
  static final Set<PdfFont> _registered = <PdfFont>{};

  /// The registered fonts, in the order in which they are tried.
  static Iterable<PdfFont> get registered => _registered;

  /// Supplies [font] to documents that are opened from now on.
  ///
  /// It is loaded when the first document needs it. Until then, and if that
  /// fails, documents show as they would without it. Registering a font again
  /// does nothing.
  static void register(PdfFont font) => _registered.add(font);

  /// Forgets all fonts, for tests.
  @visibleForTesting
  static void reset() => _registered.clear();
}
