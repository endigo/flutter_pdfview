# flutter_pdfview monorepo

Native PDF viewing for Flutter — PDFKit on iOS, Jetpack [`androidx.pdf`][androidx-pdf] by default on Android, opt-in engines for both — and a Rust renderer on the web, macOS, Windows and Linux.

**Using the plugin? You want [`packages/flutter_pdfview`](packages/flutter_pdfview) —
its README is the user-facing documentation, and it is what is published to
[pub.dev][pub].** The same documentation, as a site with search and a live demo, is at
<https://endigo.github.io/flutter_pdfview/> (source in [`website/`](website)). This file only
describes the repository layout.

## Packages

| Package | Published as | Purpose |
| --- | --- | --- |
| [`packages/flutter_pdfview`](packages/flutter_pdfview) | [`flutter_pdfview`][pub] | The app-facing plugin, plus the default Android (`androidx.pdf`, Kotlin) and iOS (PDFKit, Swift) implementations. |
| [`packages/flutter_pdfview_android_pdfium`](packages/flutter_pdfview_android_pdfium) | [`flutter_pdfview_android_pdfium`][pub-pdfium] | Deprecated PDFium engine, for apps that support Android 5 and 6. |
| [`packages/flutter_pdfview_rust`](packages/flutter_pdfview_rust) | [`flutter_pdfview_rust`][pub-rust] | The web, macOS, Windows and Linux implementation: a Rust engine with a viewer in Flutter. Included automatically. |
| [`packages/flutter_pdfview_android_rust`](packages/flutter_pdfview_android_rust) | [`flutter_pdfview_android_rust`][pub-android-rust] | Opt-in: that engine on Android 7.0 and later. |
| [`packages/flutter_pdfview_ios_rust`](packages/flutter_pdfview_ios_rust) | [`flutter_pdfview_ios_rust`][pub-ios-rust] | Opt-in: that engine on iOS 13 and later. |
| [`packages/flutter_pdfview_platform_interface`](packages/flutter_pdfview_platform_interface) | [`flutter_pdfview_platform_interface`][pub-pi] | The interface every platform implementation implements, plus the shared value types and the default method-channel implementation. |
| [`packages/react_native_pdfview`](packages/react_native_pdfview) | `@endigo/react-native-pdfview` on npm | The Rust engine in a viewer for React Native, for iOS and Android. Not part of the Dart workspace. |

The repository is a [Dart pub workspace][workspace] driven by [Melos][melos].
The plugin is [federated][federated]: adding a platform
means writing a package that extends `FlutterPdfViewPlatform` and registers
itself — the app-facing package does not need to change.

Release order matters: `flutter_pdfview_platform_interface` publishes first,
because the others depend on it, then `flutter_pdfview_rust`, then the rest.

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

[androidx-pdf]: https://developer.android.com/jetpack/androidx/releases/pdf
[apv]: https://github.com/marain87/AndroidPdfViewer
[pub]: https://pub.dev/packages/flutter_pdfview
[pub-pdfium]: https://pub.dev/packages/flutter_pdfview_android_pdfium
[pub-rust]: https://pub.dev/packages/flutter_pdfview_rust
[pub-android-rust]: https://pub.dev/packages/flutter_pdfview_android_rust
[pub-ios-rust]: https://pub.dev/packages/flutter_pdfview_ios_rust
[pub-pi]: https://pub.dev/packages/flutter_pdfview_platform_interface
[federated]: https://docs.flutter.dev/packages-and-plugins/developing-packages#federated-plugins
[workspace]: https://dart.dev/tools/pub/workspaces
[melos]: https://melos.invertase.dev
