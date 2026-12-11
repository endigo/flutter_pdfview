# flutter_pdfview monorepo

Native PDF viewing for Flutter — PDFKit on iOS, Jetpack [`androidx.pdf`][androidx-pdf] (default) or opt-in [PDFium][apv] on Android.

**Using the plugin? You want [`packages/flutter_pdfview`](packages/flutter_pdfview) —
its README is the user-facing documentation, and it is what is published to
[pub.dev][pub].** This file only describes the repository layout.

## Packages

| Package | Published as | Purpose |
| --- | --- | --- |
| [`packages/flutter_pdfview`](packages/flutter_pdfview) | [`flutter_pdfview`][pub] | The app-facing plugin, plus the default Android (`androidx.pdf`, Kotlin) and iOS (PDFKit, Swift) implementations. |
| [`packages/flutter_pdfview_android_pdfium`](packages/flutter_pdfview_android_pdfium) | [`flutter_pdfview_android_pdfium`][pub-pdfium] | Opt-in PDFium Android engine for Android 5.0–8.1, horizontal paging, or password-protected PDFs on Android 9–10. |
| [`packages/flutter_pdfview_platform_interface`](packages/flutter_pdfview_platform_interface) | [`flutter_pdfview_platform_interface`][pub-pi] | The interface every platform implementation implements, plus the shared value types and the default method-channel implementation. |

The repository is a [Dart pub workspace][workspace] driven by [Melos][melos].
The plugin is [federated][federated]: adding a platform (web, macOS, Windows)
means writing a package that extends `FlutterPdfViewPlatform` and registers
itself — the app-facing package does not need to change.

Release order matters: `flutter_pdfview_platform_interface` publishes first,
because `flutter_pdfview` depends on it.

## Working on it

```bash
dart pub global activate melos   # once
melos bootstrap                  # resolve every package against the root lockfile

melos run analyze
melos run test                   # Dart unit tests
melos run test:android           # Robolectric/JUnit suite for the Android module
melos run format
```

Running the example app:

```bash
cd packages/flutter_pdfview/example
flutter run
```

Dependencies resolve from the single lockfile at the repository root; member
packages do not carry their own. Run `melos bootstrap` after changing any
`pubspec.yaml`.

## Contributing

Issues and pull requests: <https://github.com/endigo/flutter_pdfview/issues>.
The project is [looking for maintainers][maintainers].

[androidx-pdf]: https://developer.android.com/jetpack/androidx/releases/pdf
[apv]: https://github.com/marain87/AndroidPdfViewer
[pub]: https://pub.dev/packages/flutter_pdfview
[pub-pdfium]: https://pub.dev/packages/flutter_pdfview_android_pdfium
[pub-pi]: https://pub.dev/packages/flutter_pdfview_platform_interface
[federated]: https://docs.flutter.dev/packages-and-plugins/developing-packages#federated-plugins
[workspace]: https://dart.dev/tools/pub/workspaces
[melos]: https://melos.invertase.dev
[maintainers]: https://github.com/endigo/flutter_pdfview/issues/270
