# flutter_pdfview_ios_rust

**[Documentation](https://endigo.github.io/flutter_pdfview/platforms/ios/)** · **[Live demo](https://endigo.github.io/flutter_pdfview/demo/)**

An opt-in iOS engine for [`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview),
written in Rust.

It is the engine and viewer that `flutter_pdfview` uses on the web, macOS, Windows and
Linux, so your app looks and behaves the same there and on iOS. Pages are drawn by
[hayro](https://github.com/LaurenzV/hayro) on background isolates, inside a Flutter widget
rather than a platform view.

Choose it over the default engine (PDFKit) if your app needs any of:

- **Flutter effects on the document**, such as `ColorFiltered`, `ShaderMask` or `Opacity`
- **The same viewer on every platform**, together with
  [`flutter_pdfview_android_rust`](https://pub.dev/packages/flutter_pdfview_android_rust)
- **Faster opening**, and faster jumps in scans and detailed drawings. See the
  [measurements](https://endigo.github.io/flutter_pdfview/platforms/ios/#speed-and-memory)

It adds a native library of about 6 MB to your app, or 3 MB compressed. PDFKit is part of iOS
and adds none.

## Usage

Add it **next to** `flutter_pdfview`. It must be a direct dependency of your app to replace
PDFKit:

```yaml
dependencies:
  flutter_pdfview: ^2.7.0
  flutter_pdfview_ios_rust: ^0.1.0
```

Keep importing `package:flutter_pdfview/flutter_pdfview.dart`; this package has no API of its
own. Other platforms are unaffected. iOS 13 or later is required, as with PDFKit.

If you remove this package again, run `flutter clean`. Flutter otherwise leaves the library
from the last build in your app.

**You do not need Rust.** The first build downloads the library from this repository's GitHub
releases and checks it against the SHA-256 sum published in `flutter_pdfview_rust`. To compile
it yourself instead, install [Rust](https://rustup.rs) and add this to the `pubspec.yaml` of
your app, or of your workspace's root:

```yaml
hooks:
  user_defines:
    flutter_pdfview_ios_rust:
      build_from_source: true
```

## Different from PDFKit

- **Zoom values:** `getScale` and `setScale` are relative to the fitted page, as on every other
  platform: `1.0` is fitted. PDFKit's `1.0` is one logical pixel per PDF point. Code that
  multiplies by `getFitScale()` works with both
- **Incomplete PDFs:** PDFKit can show some form fields that this engine leaves empty, such as
  signatures without an appearance

## Limitations

- **Chinese text whose font is not in the PDF** misses some characters: about a third of the
  Simplified ones, and a few of the common Traditional ones. Recent versions of iOS only have a
  complete Chinese font in a format that the engine cannot read. Fonts in the PDF, which most
  documents have, are not affected
- `enableAntialiasing`, `useBestQuality`, `enableRenderDuringScale` and `thumbnailRatio`
  have no effect, as with PDFKit
- **Privacy manifest:** the engine asks the system for details of the files it opens (`stat`), for
  which Apple wants a reason. Flutter builds the engine's framework, and gives it no
  privacy manifest. If App Store Connect reports a missing reason for
  `NSPrivacyAccessedAPICategoryFileTimestamp`, add that category to your app's
  `PrivacyInfo.xcprivacy`, with the
  [reasons](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)
  that fit where your app's files come from
- The [limitations of the engine](https://pub.dev/packages/flutter_pdfview_rust#limitations)
  apply
