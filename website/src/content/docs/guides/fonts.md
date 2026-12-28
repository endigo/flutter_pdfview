---
title: Fonts for other scripts
description: Supply fonts for Chinese, Japanese, Korean, Hindi, Thai and other text whose font is not in the PDF.
---

Most PDFs contain their fonts. For text that comes without one, the [Rust engine](/platforms/web-desktop/) uses the fonts of the
system. The web has none: there, Chinese, Japanese and Korean page text stays blank, and form
fields and notes show boxes for letters outside the Latin alphabet. Supply a font for the writing systems your
documents use, before you open them:

```dart
void main() {
  PdfFonts.register(
    PdfFont.asset('assets/NotoSansThai-Regular.ttf', scripts: {PdfScript.thai}),
  );
  PdfFonts.register(
    PdfFont.network(
      Uri.parse('https://example.com/fonts/NotoSansSC-Regular.otf'),
      scripts: {PdfScript.simplifiedChinese},
    ),
  );
  runApp(const MyApp());
}
```

- **Loaded when needed:** a font is read only when a document has text for it. The document shows at
  once, and is drawn again when the font is there.
- **Never in the way:** if a font is missing, damaged or slow, the document shows as it would without it,
  and the debug log says why.

This is mostly for the web. It also helps on Linux and Android devices that lack a font, with the Rust
engine. The system's own fonts come first there. The default engines of Android and iOS always use the
fonts of the system, and ignore yours.

## Where fonts come from

| Font | Where the file is |
|---|---|
| `PdfFont.asset(name)` | Among the assets of your app, or of a `package` |
| `PdfFont.network(uri)` | On a server. Accepts `headers` |
| `PdfFont(load)` | Wherever your function reads it, such as a cache |

Nothing is downloaded from anywhere else: without a font of yours, the text stays as it is.

On the web, the server must allow your site to read the file (CORS), and a
[Content-Security-Policy](/platforms/web-desktop/#content-security-policy) must list it in
`connect-src`. The browser can cache the file. Other platforms download it once per run.

## Which font to use

- **TrueType or OpenType**, up to 64 MiB: `.ttf` or `.otf`. WOFF and WOFF2 are not supported.
- **The Regular file**, such as `NotoSansSC-Regular.otf`, rather than a variable font. A variable font is
  drawn in its default weight, which is Thin for the Noto Sans SC of Google Fonts.
- **A font for each script:** Simplified Chinese, Traditional Chinese, Japanese and Korean draw some of the
  same characters differently. A whole Chinese font takes 5 to 10 MB, so leave it on a server unless your
  app must work offline. The Thai one takes 40 KB.

The [Noto fonts](https://github.com/notofonts) cover every script and are free to use in apps.

If two fonts are for the same script, the first one you registered is used, and the next one if it
cannot be loaded.

## What it does not do

- Documents that are already open do not notice a font that you register later. Open them again.
- In PDFs larger than 128 MiB, page text gets the font, but form fields and notes do not.
- A supplied font does not change what can be searched and selected: that is the text in the document.
