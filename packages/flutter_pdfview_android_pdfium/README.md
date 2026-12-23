# flutter_pdfview_android_pdfium

**[Documentation](https://endigo.github.io/flutter_pdfview/platforms/android/)** · **[Live demo](https://endigo.github.io/flutter_pdfview/demo/)**

The opt-in **PDFium** Android engine for [`flutter_pdfview`](https://pub.dev/packages/flutter_pdfview).

Since `flutter_pdfview` 2.0, Android renders PDFs with Android's own PDF
engine through Jetpack [`androidx.pdf`](https://developer.android.com/jetpack/androidx/releases/pdf),
so apps no longer ship PDFium. That engine scrolls vertically only, needs
Android 9 (API 28), and requires the app to compile against SDK extension 19.
Add this package if your app needs any of:

- **Horizontal paging**: `swipeHorizontal`, `pageFling`, `pageSnap`
- **Android 5.0–8.1** (API 21–27)
- **Password-protected PDFs on Android 9–10** (API 28–29)

It is the engine `flutter_pdfview` 1.x used (AndroidPdfViewer on PDFium), with
the same behaviour.

## Usage

Add it **next to** `flutter_pdfview` — it must be a direct dependency of your
app to replace the default Android engine:

```yaml
dependencies:
  flutter_pdfview: ^2.3.0
  flutter_pdfview_android_pdfium: ^1.2.0
```

Keep importing `package:flutter_pdfview/flutter_pdfview.dart`; this package
has no Dart API of its own. iOS is unaffected. With this package the default
engine is left out of your build entirely, so its `minSdk 28` and
`compileSdkExtension 19` requirements do not apply.

If your Android project configures `dependencyResolutionManagement` in
`android/settings.gradle`, use `RepositoriesMode.PREFER_SETTINGS` (this plugin's
Gradle file also declares project repositories for standard Flutter apps) and
add JitPack:

```groovy
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        google()
        mavenCentral()
        maven { url 'https://jitpack.io' }
    }
}
```

## Limitations

- No text layer: `searchText` and the other text-layer methods throw
  `UnsupportedError`, and `isTextLayerSupported()` returns `false`
- One page at a time, from left to right: `pageMode` and `rtl` have no effect
- `getOutline` returns titles and pages, but no places on the page (`target`) and no web
  addresses (`uri`). It stops after 10,000 entries, 32 levels or a million characters of titles
- With `animatePageChanges: false`, dragging a zoomed page can still move into the next one
- In sepia, a `backgroundColor` lighter than the paper comes out as the paper color
- Adds the PDFium native libraries (several MB per CPU architecture) to your app
