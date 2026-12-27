import 'package:flutter_pdfview/flutter_pdfview.dart';

/// Supplies the fonts that `assets/demo-fonts.pdf` does not contain.
///
/// The Chinese font has only the characters of that document. An app would use a
/// whole font, and can leave it on a server with [PdfFont.network].
void registerDemoFonts() {
  PdfFonts.register(
    PdfFont.asset('assets/fonts/NotoSansSC-demo.otf', scripts: {PdfScript.simplifiedChinese}),
  );
  PdfFonts.register(
    PdfFont.asset('assets/fonts/NotoSansDevanagari-Regular.ttf', scripts: {PdfScript.devanagari}),
  );
  PdfFonts.register(
    PdfFont.asset('assets/fonts/NotoSansThai-Regular.ttf', scripts: {PdfScript.thai}),
  );
}
