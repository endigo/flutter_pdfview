import 'package:flutter/foundation.dart';

/// What the engine that draws the PDF cannot do: a short reason to show next to
/// a disabled option, or null where the option works.
///
/// Before a controller can report its capabilities, use the build hint. Pass it when you
/// add one to this example: `--dart-define=PDFVIEW_ENGINE=pdfium` (or `rust`).
abstract final class EngineLimits {
  static const String _androidEngine = String.fromEnvironment(
    'PDFVIEW_ENGINE',
    defaultValue: 'androidx',
  );

  static bool _is(String engine) =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android && _androidEngine == engine;

  static String? get twoPages =>
      _is('pdfium') ? 'The PDFium engine shows one page at a time.' : null;

  static String? get horizontal =>
      _is('androidx') ? 'Android’s default engine scrolls vertically only.' : null;

  static String? get rtl => _is('androidx') || _is('pdfium')
      ? 'This Android engine shows pages from left to right.'
      : null;
}
