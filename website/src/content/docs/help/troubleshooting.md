---
title: Troubleshooting
description: Fixes for blank views, build errors, gestures and unsupported features.
---

### Nothing shows, or the view stays blank

Add an `onError` callback first: every engine reports why a document did not open (file not
found, asset not listed in `pubspec.yaml`, not a PDF, password needed, HTTP status).

### The Android build fails mentioning `androidx.pdf`, `minSdkVersion` or `compileSdkExtension`

Apply the [Android setup](/start/installation/#platform-setup), or add an
[engine](/platforms/android/) that supports older Android versions.

### Android: "Trying to create a platform view of unregistered type: plugins.endigo.io/pdfview"

The app is running without the plugin registered; the PDF is not the cause. Most often the
package was added while the app was running. Stop the app, run `flutter clean`, then
`flutter run`: hot reload and hot restart are not enough.

If your activity overrides `configureFlutterEngine`, call
`super.configureFlutterEngine(flutterEngine)`, which registers the plugins. A `FlutterEngine`
you create yourself registers them too, unless you pass `false` for
`automaticallyRegisterPlugins`; then call `GeneratedPluginRegistrant.registerWith(flutterEngine)`.

### Swiping does not work inside a `ListView`, `PageView` or scroll view

The parent claims the gesture first. See
[Inside a scrollable widget](/guides/gestures/#inside-a-scrollable-widget).

### `onTap` on a `GestureDetector` around the PDF never fires

Use `PDFView.onTap`; see [Taps](/guides/gestures/#taps).

### A password-protected PDF does not open on an Android 9–10 device

The default engine can only open protected files on Android 15, or Android 11+ with the PDF
system update; elsewhere `onError` says so. Add [another engine](/platforms/android/) if you
need them there.

### `searchText` throws `UnsupportedError`

That device or engine has no text layer. Check `isTextLayerSupported()` before showing search
UI. See [Text layer](/guides/text-layer/).

### `swipeHorizontal` does nothing on Android

The default engine scrolls vertically only. Add the
[Rust or PDFium engine](/platforms/android/).

### Changing `fitPolicy` or `spacing` has no effect

They are read when the view is created. Give the `PDFView` a new `Key`. See
[Changing options](/reference/options/#changing-options-while-the-document-is-open).

### `ColorFiltered`, `ShaderMask` or `BackdropFilter` have no effect on iOS

This is a Flutter platform-view limit. They work with the
[Rust engine](/platforms/ios/#the-rust-engine); see also [the workarounds](/platforms/ios/#flutter-effects-over-the-viewer).

### Android: a network document opens in debug, but not in the released app

Add the internet permission to the main manifest. Flutter's template has it only for debug and
profile builds. See [Platform setup](/start/installation/#platform-setup).

### A network document does not open on the web

The server must allow your site to read the file (CORS), including any custom headers. The
browser's console names the blocked request.

### Form fields are missing on Android

Usually a broken appearance stream in the PDF; see [Form fields](/help/forms/).

Still stuck? [Open an issue](https://github.com/endigo/flutter_pdfview/issues) with the platform, engine, Flutter version and, if you
can, the PDF.
