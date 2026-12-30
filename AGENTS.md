# AGENTS.md

Guidance for coding agents that work in this repository.

## Project Overview

This is a Flutter plugin that shows PDFs on iOS, Android, web, macOS, Windows and Linux:
- **iOS**: Uses native PDFKit (iOS 13.0+), implemented in Swift. `packages/flutter_pdfview_ios_rust` is an opt-in override that uses the Rust engine below
- **Android**: Uses Jetpack androidx.pdf (Android's own renderer, `PdfView` + `SandboxedPdfLoader`), implemented in Kotlin. The 1.x AndroidPdfViewer/PDFium engine lives on as the deprecated, opt-in `packages/flutter_pdfview_android_pdfium` package (no new features; federated override: an app that depends on it directly gets it instead). `packages/flutter_pdfview_android_rust` is opt-in the same way and uses the Rust engine below
- **Web, macOS, Windows, Linux**: `packages/flutter_pdfview_rust`, a Rust engine ([hayro](https://github.com/LaurenzV/hayro)) with a viewer written in Flutter. Endorsed, so apps get it without adding it
- **React Native** (iOS and Android): `packages/react_native_pdfview`, a separate viewer on the same Rust engine. It is an npm package and not part of the Dart workspace; see its `README.md`

## Repository Layout

This is a **Dart pub workspace monorepo** driven by [Melos](https://melos.invertase.dev). The
repository root is not a publishable package — it only declares the workspace.

```
melos.yaml is inlined into the root pubspec.yaml (`melos:` key)
pubspec.yaml              workspace root: `workspace:` members + melos scripts
pubspec.lock              the single lockfile; member packages must not have one
scripts/                  repo-wide helper scripts
packages/
  flutter_pdfview/        THE APP-FACING PACKAGE — all paths below are relative to here
    lib/
    android/
    ios/
    test/
    example/
  flutter_pdfview_platform_interface/   the shared interface (published separately)
    lib/
    test/
  flutter_pdfview_android_pdfium/       opt-in PDFium engine for Android
  flutter_pdfview_android_rust/         opt-in Rust engine for Android: a hook and a content: URI reader
  flutter_pdfview_ios_rust/             opt-in Rust engine for iOS: a hook
  flutter_pdfview_rust/                 web, macOS, Windows and Linux
    rust/                 the engine: a standalone cargo workspace with a C ABI
    hook/build.dart       bundles the native library into desktop apps
    lib/src/engine/       Dart bindings: ffi/ (isolate pool) and web/ (Web Worker)
    lib/src/viewer/       the viewer widget and its controller
    tool/                 wasm build, release checks and release steps
  react_native_pdfview/                 React Native viewer (npm), with copies of the engine's header and prebuilt.json
```

Paths in the rest of this file are relative to `packages/flutter_pdfview/` unless they start
with `packages/`. Run `melos bootstrap` (or `flutter pub get` at the root) after changing any
`pubspec.yaml`; do not run `flutter pub get` inside a member package expecting an isolated
resolve.

The plugin is **federated**. `flutter_pdfview` depends on
`flutter_pdfview_platform_interface`, which resolves to the local package inside this
workspace and to the published one on pub.dev — so the interface must be **published first**.
The Android and iOS implementations still live inside the app-facing package. The other platforms
are implemented by `flutter_pdfview_rust`, which extends `FlutterPdfViewPlatform` and is listed as
`default_package` in the app-facing pubspec.

## Key Commands

### Development & Testing

Prefer the melos scripts from the repository root — they run across every package:

```bash
melos bootstrap        # resolve the workspace (needed after any pubspec change)
melos run analyze
melos run test         # Dart unit tests
melos run test:android # Robolectric/JUnit suite for the Android module
melos run format
melos run format-check
```

Working inside the package directly:

```bash
cd packages/flutter_pdfview

flutter test
flutter test test/flutter_pdfview_test.dart   # a single file
flutter analyze
dart format .
```

### Example App
```bash
cd packages/flutter_pdfview/example
flutter run

# Build example for specific platform
flutter build ios
flutter build apk
```

### Publishing

Publish by pushing a tag; `.github/workflows/publish.yml` publishes one package per tag, after
checking that the tag's version matches the package's `pubspec.yaml`, then creates its GitHub
release with the notes of the package's `CHANGELOG.md`:

| Tag | Package |
|---|---|
| `v<version>` (e.g. `v2.0.0`) | `packages/flutter_pdfview` |
| `flutter_pdfview_platform_interface-v<version>` | `packages/flutter_pdfview_platform_interface` |
| `flutter_pdfview_android_pdfium-v<version>` | `packages/flutter_pdfview_android_pdfium` |
| `flutter_pdfview_rust-v<version>` | `packages/flutter_pdfview_rust` |
| `flutter_pdfview_android_rust-v<version>` | `packages/flutter_pdfview_android_rust` |
| `flutter_pdfview_ios_rust-v<version>` | `packages/flutter_pdfview_ios_rust` |
| `react_native_pdfview-v<version>` | `packages/react_native_pdfview`, to npm as `@endigo/react-native-pdfview` with `publish-npm.yml` |

Push the interface's tag first when a release needs a new interface version. Publish
`flutter_pdfview_rust` before a `flutter_pdfview` that needs it, and its engine release
(`flutter_pdfview_rust-engine-v<version>`) before that: see `packages/flutter_pdfview_rust/tool/README.md`. Each package needs
automated publishing enabled on pub.dev with the matching tag pattern (`v{{version}}`, etc.).

Breaking changes, including a new default engine or a higher minimum platform version, go out as a
beta first (`3.0.0-beta.1`). Make it stable after at least 7 days on pub.dev or npm without a serious
regression; otherwise publish the next beta and wait again. Bug fixes and small features can go out as
stable directly.

To publish by hand instead, run from the package directory, never the workspace root (the root
is `publish_to: none`). For `flutter_pdfview_rust`, run `tool/build_wasm.sh` first: git does not
have the web engine, and pub does not warn when it is missing:

```bash
cd packages/flutter_pdfview
flutter pub publish --dry-run
flutter pub publish
```

## Architecture

### Plugin Structure

1. **Platform interface** (`packages/flutter_pdfview_platform_interface/`):
   - `FlutterPdfViewPlatform` — what an implementation extends; `buildView` returns the widget
     hosting the native view. Implementations **extend**, never implement (token check).
   - `PdfViewPlatformController` — per-view operations (paging, zoom, scroll, screenshot, unlock)
   - `PdfViewSettings` / `PdfViewCreationParams` — the wire format shared by all implementations,
     including the runtime diff (`updatesMap`) that avoids remounting
   - `PdfViewCallbacks` — the viewer events an implementation reports back
   - `MethodChannelFlutterPdfView` — the default implementation: `UiKitView` (iOS),
     `PlatformViewLink` + `initExpensiveAndroidView` (Android hybrid composition), and an
     explanatory `Text` on unsupported platforms
   - Adding a setting means touching `PdfViewSettings` here, then the widget field and the natives.

2. **Core Dart API** (`lib/flutter_pdfview.dart`):
   - A single library; everything under `lib/src/` is a `part` of it, not an importable library.
     Adding a file there means adding a matching `part` directive to `lib/flutter_pdfview.dart`.
     The one exception is `lib/src/download/`, a small internal library imported conditionally
     (`dart:io` vs. a stub) because a `part` cannot carry its own imports.
   - Re-exports the shared value types from the platform interface, so the public import path
     for users is unchanged.
   - `lib/src/pdf_view.dart` — the `PDFView` widget; delegates view construction to
     `FlutterPdfViewPlatform.instance.buildView` and owns remount/generation logic
   - `lib/src/pdf_view_controller.dart` — `PDFViewController`, a thin wrapper over a
     `PdfViewPlatformController`
   - `lib/src/pdf_view_settings.dart` — builds `PdfViewSettings` / `PdfViewCallbacks` from the
     widget, and resolves `PdfColorMode.system` before it reaches the interface
   - `lib/src/pdf_document.dart`, `pdf_page_thumbnail.dart` — pages drawn without a viewer, through
     `FlutterPdfViewPlatform.openDocument` (channel `plugins.endigo.io/pdf_documents` on Android and iOS)
   - `lib/src/pdf_source.dart` — `PdfSource` (`file`, `asset`, `bytes`, `uri`, `network`).
     Assets are sent as `assetPath` and resolved natively; network sources are downloaded in Dart
     (`lib/src/download/`) and sent as `filePath`; URIs are sent as `filePath` strings
   - `lib/src/types.dart` — only `PDFViewCreatedCallback`; the rest live in the interface

3. **Android Implementation** (`android/src/main/kotlin/io/endigo/plugins/pdfviewflutter/`):
   - `PDFViewFlutterPlugin.kt` - Plugin registration
   - `FlutterPDFView.kt` - Android view implementation on androidx.pdf `PdfView` (loading,
     zoom/position, links, password, screenshot, text layer)
   - `ViewportMath.kt` - Pure fit/scale/page/search math (relative scale ↔ PdfView's absolute zoom)
   - `TouchInterceptLayout.kt` - Container that sees touches first (onTap, enableSwipe: false)
   - `PDFViewFactory.kt` - Factory for creating platform views
   - `AnnotationLayer.kt` - View on top of the PDF that draws the app's highlights and markers; the
     PDFium package has its own copy
   - `PdfColorMatrix.kt` - Luminance-preserving inversion for dark mode, and the sepia tint
   - The PDFium engine (`packages/flutter_pdfview_android_pdfium/android/`, Kotlin package
     `io.endigo.plugins.pdfviewflutter.pdfium`) keeps `PDFLinkHandler.kt` and the 1.x behaviour

4. **iOS Implementation** (`ios/flutter_pdfview/Sources/flutter_pdfview/`):
   - `FlutterPDFView.swift` - iOS view implementation using PDFKit
   - Plugin registration keeps the `FLTPDFViewFlutterPlugin` class name for compatibility
   - A small Objective-C shim target retains `NSException` guards around PDFKit

5. **Rust engine and viewer** (`packages/flutter_pdfview_rust/`):
   - `rust/include/flutter_pdfview_engine.h` is the contract. Native and wasm builds share it, and
     the wasm module has no imports. Changing it means raising the ABI version in the header,
     `rust/src/lib.rs`, `ffi/bindings.dart` and `web/assets/pdf_worker.js`
   - `lib/src/engine/engine.dart` is the Dart contract the viewer codes against. Nothing in it
     blocks the UI isolate
   - `rust/src/limits.rs` refuses only documents that expand without bound. Do not add limits that
     real documents can reach: hayro copes with damaged and recursive input by itself
   - Needs Rust in this repository (the hook runs cargo). Apps that use the published package
     download a library whose checksum is in `prebuilt.json`
   - On phones the library belongs to `flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust`,
     because a package can only bundle libraries under its own name. Their hooks call
     `buildAndroidEngineLibrary` and `buildIosEngineLibrary` here, and `ffi/library.dart` looks
     the functions up by file name instead of through `@Native`
   - The wasm module is not in git. Build it with `tool/build_wasm.sh` before running on the web
   - The root `.gitignore` ignores every `build/` folder, so never name a source folder `build`

### Communication Flow

1. Flutter app creates `PDFView` widget with configuration
2. Platform view is created via `plugins.endigo.io/pdfview` channel
3. Native implementation renders PDF and sends callbacks via method channel
4. Events flow back to Flutter: `onRender`, `onPageChanged`, `onError`, `onTap`,
   `onPasswordRequired`, `onTextSelectionChanged`, `onSearchResultChanged`, etc.

### Key Features

- **Document sources** (`PDFView.source` / `PdfSource`): asset, file, `file:`/`content:` URI,
  bytes, network URL. `filePath` / `pdfData` still work
- **Navigation**: Page navigation (optional Android `setPage(withAnimation:)`), swipe,
  horizontal/vertical scrolling, page alignment, optional inter-page `spacing`
- **Page layout**: `pageMode` (one page, two, or two from 600 logical pixels of width; not PDFium),
  `rtl` (iOS and Rust viewer), `animatePageChanges` (horizontal paging only)
- **Rendering Options**: Color mode (light/dark/sepia/system), auto-spacing, page snap, fit policies
- **Security**: Password-protected PDF support with `onPasswordRequired` / `unlock()`
- **Text layer (iOS + Android default engine)**: find-in-document (`searchText` /
  next/previous match), selection, and `enableCopy` to suppress the copy path (#137 #285 #108).
  The PDFium package has no text layer — `isTextLayerSupported()` is `false` and query methods
  throw `UnsupportedError` (check first; never treat empty results as “unsupported”)
- **Outline**: `getOutline()`, behind `isOutlineSupported()` (not on Android's default engine)
- **Callbacks**: Page change, render complete, error handling, link handling, tap (`onTap`, and
  `onPageTap` with the position in PDF points), search / selection (iOS)
- **Controller Methods**: `getPageCount()`, `getCurrentPage()`, `setPage()`, `setZoomLimits()`,
  `getScreenshot()`, `unlock()`, plus text-layer methods when supported

## Platform-Specific Considerations

### iOS
- Minimum iOS version: 13.0 (as of v1.4.5)
- Swift 5.9; verified against both Swift Package Manager and CocoaPods
- PDFKit text layer: search highlights, selection, copy control
- Platform-view compositing limits apply: `ColorFiltered` / `ShaderMask` / `BackdropFilter`
  ancestors do not affect the native view (see #213)
- Rust package: run `flutter clean` in the example after removing it, as on Android. `getScale` is
  relative to the fitted page, unlike PDFKit's. The integration tests tell the engines apart with
  `--dart-define=PDFVIEW_ENGINE=rust`

### Android
- Default engine: minimum SDK 28, compile SDK 36 with `compileSdkExtension 19` (required by
  androidx.pdf in the plugin *and* the app). Vertical scrolling only
- PDFium package: minimum SDK 21; horizontal paging; no text layer
- Rust package: minimum SDK 24; horizontal paging and text layer. Run `flutter clean` in the example
  after removing it, or the library from the last build stays in the app
- Kotlin, JVM target 17. KGP is applied whenever AGP's built-in Kotlin is off — via
  `pluginManager.apply`, never an `apply plugin:` line, which Flutter text-matches
- True hybrid composition (`initExpensiveAndroidView`)
- CI (`.github/workflows/ci.yml`) builds the example with each engine and runs both suites

### Web, macOS, Windows, Linux
- No platform view: the viewer is ordinary Flutter, so `Opacity`, `ColorFiltered` and clips apply
- Flutter 3.44 or later. macOS apps that open network URLs need the network client entitlement
- CI builds and tests all four; the desktop job checks that the engine is in the app bundle

## Testing Approach

Dart tests live in `test/` and cover creation params, settings diffing, fit/scale math, page
alignment, password handling, and the controller. The platform interface has its own suite under
`packages/flutter_pdfview_platform_interface/test/` covering the wire format, the token check,
the method-channel controller, and text-layer method-channel decoding
(`test/text_layer_test.dart`). `melos run test` runs both.

Android has a Robolectric/JUnit suite run via `melos run test:android` (wraps
`scripts/run_android_unit_tests.sh`; set `ANDROID_MODULE=packages/flutter_pdfview_android_pdfium/android`
for the PDFium package, whose suite includes `FlutterPDFViewTextLayerTest` for the
unsupported-path codes, or `packages/flutter_pdfview_android_rust/android` for the Rust
package). It needs Java 21: with Java 17, `FlutterPDFViewLayoutTest`, which lays out a real `PdfView`,
is skipped. Keep all green.

`flutter_pdfview_rust` has three suites:

```bash
cd packages/flutter_pdfview_rust
(cd rust && cargo test --release)    # the engine through its C ABI
flutter test                         # hook, native bindings and viewer
tool/build_wasm.sh && flutter test --platform chrome test/engine/web_engine_test.dart
```

`scripts/compare/` draws test PDFs with the Rust engine and with PDFium and fails on new
differences; CI runs it. Add a PDF there when changing how pages are drawn. `scripts/bench/`
measures scans and large files.

`example/integration_test/` drives the real native viewers end to end (`password_test.dart`,
`text_layer_test.dart`, `layout_test.dart`, `page_tap_test.dart`, `outline_test.dart`, `annotation_test.dart`, `pdf_document_test.dart`); `all_suites.dart`
runs them all, so add new files there. `landscape_test.dart` stays last, because a busy iOS simulator
can ignore the request to turn back. Fixtures: `scripts/make_text_pdf.py` → `assets/demo-text.pdf`,
`scripts/make_fonts_pdf.py` → `assets/demo-fonts.pdf` (Chinese, Hindi and Thai without fonts),
`scripts/make_outline_pdf.py` → `assets/demo-outline.pdf` (outline, rotated, cropped and wide pages).

The example app is a showcase, one screen per file under `example/lib/src/`:
- `reader_screen.dart`: the full reader (slider, go to page, contents, zoom, display
  settings, search, password prompt, screenshots, error state). The feature demos open it with
  different `demo_documents.dart` entries (text, protected, links, contents,
  landscape, corrupted). `engine_limits.dart` says what the engine cannot do
- `sources_screen.dart`: every `PdfSource`, each with copyable code
- `annotate_screen.dart`: highlights from selected text, markers, and removing them with a tap
- `pages_screen.dart`: every page as a `PdfPageThumbnail`
- `playground_screen.dart`: every option live (runtime vs creation-time), an event log
  of every callback, and generated `PDFView(...)` code
- `test/widget_test.dart` drives these screens with the native view mocked; keep it
  green when a screen changes, and add a demo here when adding a feature

## Common Development Tasks

### Adding a New Feature
1. If it crosses the platform boundary (a new setting, controller method, or callback), add it to
   `packages/flutter_pdfview_platform_interface/` first — `PdfViewSettings`, `PdfViewCallbacks`, or
   `PdfViewPlatformController` plus its `MethodChannel*` implementation. New interface members need
   a default implementation so existing implementations do not break. Do not add members to
   `PdfViewPlatformController`: published implementations `implement` it. Put new operations in a
   class of their own, like `PdfOutlinePlatformController`, and test for it with `is`.
2. Surface it in the Dart API under `lib/src/` (add a `part` directive if you add a file)
3. Implement in Android (`android/src/main/kotlin/`)
4. Implement in iOS (`ios/flutter_pdfview/Sources/`)
5. Add tests in both packages' `test/` directories, and Android unit tests alongside the existing
   suite
6. Update example app to demonstrate the feature
7. Update `packages/flutter_pdfview/README.md` and both `CHANGELOG.md` files

### Debugging Platform Code
- **Android**: Open `packages/flutter_pdfview/android/` in Android Studio, attach debugger
- **iOS**: Open `packages/flutter_pdfview/example/ios/Runner.xcworkspace` in Xcode, use breakpoints

### Version Updates
1. Update version in `packages/flutter_pdfview/pubspec.yaml`
2. Update `packages/flutter_pdfview/CHANGELOG.md` with changes
3. Run tests and example app
4. Merge, then publish by pushing the tag: see [Publishing](#publishing)
