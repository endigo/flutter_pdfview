---
title: Contributing
description: Work on flutter_pdfview, run its tests, and improve these docs.
---

Issues and pull requests are welcome on [GitHub](https://github.com/endigo/flutter_pdfview/issues).

## The repository

A [Dart pub workspace](https://dart.dev/tools/pub/workspaces) driven by
[Melos](https://melos.invertase.dev), with every package under `packages/`:

```bash
dart pub global activate melos   # once
melos bootstrap                  # resolve every package against the root lockfile

melos run analyze
melos run test                   # Dart unit tests
melos run test:android           # Robolectric/JUnit suite for the Android module
melos run format
```

Dependencies resolve from the single lockfile at the repository root. Run `melos bootstrap`
after changing any `pubspec.yaml`.

## The example app

```bash
cd packages/flutter_pdfview/example
flutter run
```

`example/integration_test/` drives the real viewers end to end, and `example/test/` the
screens with the viewer mocked. A new feature gets a demo in the example app.

To run the example with an opt-in Android engine, add the engine's package to the example
first, as CI does, then pass the matching define. The define only tells the example which
engine's limits to show; the dependency is what swaps the engine:

Inside the repository the Rust engine builds from source, so it needs
[Rust](https://rustup.rs), the Android NDK (from Android Studio's SDK Manager) and the Rust
targets for your device:

```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
```

```bash
cd packages/flutter_pdfview/example
dart pub add 'flutter_pdfview_android_rust:{"path":"../../flutter_pdfview_android_rust"}'
flutter run --dart-define=PDFVIEW_ENGINE=rust   # or pdfium, with flutter_pdfview_android_pdfium
```

On iOS the Rust engine needs the target of your iPhone or simulator:

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
cd packages/flutter_pdfview/example
dart pub add 'flutter_pdfview_ios_rust:{"path":"../../flutter_pdfview_ios_rust"}'
flutter run --dart-define=PDFVIEW_ENGINE=rust
```

Revert the `pubspec.yaml` change before committing.

## These docs

The site lives in [`website/`](https://github.com/endigo/flutter_pdfview/tree/main/website) and is built with
[Starlight](https://starlight.astro.build). Each page has an **Edit page** link at the bottom.

```bash
cd website
npm ci
npm run dev   # http://localhost:4321/flutter_pdfview/
```

A push to `main` that changes `website/`, `doc/`, `packages/` or the docs workflow publishes
the site and the [live demo](/demo/) to GitHub Pages. To publish after any other change, run
the **Docs** workflow by hand.
