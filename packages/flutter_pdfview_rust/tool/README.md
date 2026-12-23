# Releasing flutter_pdfview_rust

Apps do not need Rust: while an app is built, `hook/build.dart` downloads the
engine library for its platform from a GitHub release and checks it against the
checksums in `prebuilt.json`. Those files must exist before the package is
published, so a release has two steps.

1. **Engine.** When anything under `rust/` changed since the last engine
   release, raise `version` in `rust/Cargo.toml`, merge, and push the tag
   `flutter_pdfview_rust-engine-v<version>`. `engine-release.yml` builds the
   libraries and attaches them, with a new `prebuilt.json`, to a GitHub release.
   Commit that `prebuilt.json` to this package.
2. **Package.** Update `version` in `pubspec.yaml` and the changelog, merge, and
   push the tag `flutter_pdfview_rust-v<version>`. `publish.yml` downloads every
   library and compares its checksum, builds the WebAssembly module into the
   package and publishes it to pub.dev.

Publish this package before a `flutter_pdfview` version that depends on it, and before
`flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust`, which take their libraries from
the same engine release (tags `flutter_pdfview_android_rust-v<version>` and
`flutter_pdfview_ios_rust-v<version>`).

Inside this repository the hook always builds the engine from `rust/` with
cargo, so local changes take effect without a release. A macOS release build is
universal and needs both targets:

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
```

Android builds with `flutter_pdfview_android_rust` need the Android NDK and:

```sh
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
```

iOS builds with `flutter_pdfview_ios_rust` need Xcode and the target of the iPhone or simulator:

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
```
