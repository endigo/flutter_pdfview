# flutter_pdfview_android_rust

**[Documentation](https://endigo.github.io/flutter_pdfview/platforms/android/)** · **[Live demo](https://endigo.github.io/flutter_pdfview/demo/)**

An opt-in Android engine for [`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview),
written in Rust.

It is the engine and viewer that `flutter_pdfview` uses on the web, macOS, Windows and
Linux, so your app looks and behaves the same there and on Android. Pages are drawn by
[hayro](https://github.com/LaurenzV/hayro) on background isolates, inside a Flutter widget
rather than a platform view.

Choose it over the default engine (`androidx.pdf`) if your app needs any of:

- **Horizontal paging**: `swipeHorizontal`, `pageFling`, `pageSnap`
- **Right-to-left reading** (`rtl`) and the **contents** of a document (`getOutline`)
- **Android 7.0–8.1** (API 24–27)
- **Text search, selection and password-protected PDFs on every device.** The default engine
  has them only on Android 15, or Android 11 and later with the PDF system update
- **Flutter effects on the document**, such as `ColorFiltered` or `Opacity`

It adds a native library of 4–7 MB per CPU architecture to your app. The default engine adds
none.

## Usage

Add it **next to** `flutter_pdfview`. It must be a direct dependency of your app to replace
the default Android engine:

```yaml
dependencies:
  flutter_pdfview: ^2.3.0
  flutter_pdfview_android_rust: ^0.1.3
```

Keep importing `package:flutter_pdfview/flutter_pdfview.dart`; this package has no API of its
own. Other platforms are unaffected. The default engine is left out of your build, so its
`minSdk 28` and `compileSdkExtension 19` requirements do not apply.

If you remove this package again, run `flutter clean`. Flutter otherwise leaves the library
from the last build in your app.

**You do not need Rust.** The first build downloads the library for each architecture from
this repository's GitHub releases and checks it against the SHA-256 sum published in
`flutter_pdfview_rust`. To compile it yourself instead, install [Rust](https://rustup.rs) and
the Android NDK, and add this to the `pubspec.yaml` of your app, or of your workspace's root:

```yaml
hooks:
  user_defines:
    flutter_pdfview_android_rust:
      build_from_source: true
```

## Limitations

- `enableAntialiasing`, `useBestQuality`, `enableRenderDuringScale` and `thumbnailRatio`
  have no effect
- Available for `arm64-v8a`, `armeabi-v7a` and `x86_64`
- The [limitations of the engine](https://pub.dev/packages/flutter_pdfview_rust#limitations)
  apply
