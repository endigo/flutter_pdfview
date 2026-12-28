# react-native-pdfview

Private React Native 0.88+ package for the New Architecture. Both views use the Rust engine 0.5.0 through ABI v5. Gradle and CocoaPods download the released binaries and verify their SHA-256 digests against `engine/prebuilt.json`. The example consumes this directory through a local npm dependency.

For source builds set `PDFVIEW_BUILD_FROM_SOURCE=1` for Gradle or before pod install, install the matching Rust targets and set `PDFVIEW_RUST_DIR` to the absolute path of the engine crate if outside this checkout.

## Install in another app

Run `npm pack` here and install the resulting tarball in the app with `npm install /path/to/react-native-pdfview-0.0.1.tgz`. Run `pod install` in the app's iOS folder. For Expo SDK 58, run `npx expo prebuild` and compile a native build. Autolinking handles the component and module without a config plugin. Expo Go does not contain this renderer. Builds need Node, curl, the Android NDK and, on macOS, Xcode.

## API

```tsx
import {useRef} from 'react';
import {PdfView, getPageText, type PdfViewRef} from 'react-native-pdfview';

function Reader({source}: {source: string}) {
  const pdf = useRef<PdfViewRef>(null);
  return (
    <PdfView
      ref={pdf}
      style={{flex: 1}}
      source={source}
      page={0}
      spacing={8}
      minZoom={1}
      maxZoom={4}
      backgroundColor="#d8deda"
      onLoad={({pageCount}) => console.log(pageCount)}
      onPageChanged={({page}) => console.log(page)}
      onTap={({page, x, y}) => console.log(page, x, y)}
      onError={({code, message}) => console.warn(code, message)}
    />
  );
}
```

- Page indices are zero-based. Changing `page` jumps once. Reading by touch does not require mirroring the current index back into props. A jump outside the document clamps to the nearest end.
- `pdf.current?.setPage(2)` goes to the third page. `pdf.current?.setZoom(3)` zooms around the center. Double tap zooms around the tap. Both animate for 200 ms and stop on touch. Zoom 1 fits each page to the width. Spacing uses layout units at zoom 1 and scales with the document.
- A tap reports PDF points from the top left of the rotated crop box. Gaps and double taps do not emit a single tap.
- Use an app-readable path, a local `file:` URI, or an HTTP(S) URL. Plain HTTP requires the host's transport policy to allow it. The example also accepts `asset:///demo.pdf` for a packaged asset. Remote documents finish downloading before open.
- Pass `password` as a string. To retry, change it without changing the source. A missing password differs from an empty one. Remount the view to reopen a changed file or retry a failed download at the same URL.
- `await getPageText(source, 0)` returns a string. Each call opens a separate snapshot, downloads again for URLs, and supports documents that open without a password. It does no OCR.
- Errors use `invalid`, `passwordMissing`, `passwordIncorrect`, `unsupportedEncryption`, `argument`, `tooLarge`, `file`, `network`, `memory` or `internal`. Text errors reject the promise with a `code`.

## Build and check Android

Use Node 22.13+ on the 22 line, Java 17, Android SDK platform 37.0, build tools 37.0.0, CMake 3.22.1 and NDK 28.2.13676358. The example targets arm64-v8a. The library also supports armeabi-v7a and x86_64. Gradle compiles the JNI bridge with the NDK. The APK bundles Hermes bytecode and uses the local debug signing key for testing.

From this package on the prepared Mac, run the following in one shell.

```sh
tools="$(cd ../../.. && pwd)/tools"
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME="$tools/android-sdk" ANDROID_USER_HOME="$tools/android-user"
export ANDROID_SDK_ROOT="$ANDROID_HOME" GRADLE_USER_HOME="$tools/gradle"
export CARGO_HOME="$tools/cargo" CARGO_TARGET_DIR="$tools/target" CARGO_BUILD_JOBS=4
export npm_config_cache="$tools/npm" TMPDIR="$tools/tmp" CMAKE_BUILD_PARALLEL_LEVEL=4
export PATH="$JAVA_HOME/bin:$PATH"
(cd example && npm ci --ignore-scripts --no-audit --no-fund && npm run typecheck)
(cd example/android && ./gradlew --max-workers=4 :react-native-pdfview:testDebugUnitTest \
  :app:assembleRelease :app:assembleReleaseAndroidTest)
bash tests/apk.sh
bash tests/abi.sh
cargo test --locked -j4 --manifest-path ../flutter_pdfview_rust/rust/Cargo.toml -- --test-threads=4
```

Both local documents come from the existing Flutter example assets at build time. The Online tab uses a public revision of the same repository.

### Instrumented phone test

Use one unlocked arm64 phone with Android 8 or later, a portrait screen tall enough to show the first page gap, and network access for Online. The runner dispatches touch events directly to the example activity. It captures only that window with PixelCopy. Both APKs use the same test key and the app runs bundled release JavaScript.

```sh
out=example/android/app/build/outputs/apk
adb install -r "$out/release/app-release.apk"
adb install -r -t "$out/androidTest/release/app-release-androidTest.apk"
adb shell am instrument -w dev.fpvtest.rnpdf.test/.ReaderInstrumentation
adb logcat -d -s FPVRN:I '*:S'
for shot in 3x pinch flings; do
  adb pull "/sdcard/Android/data/dev.fpvtest.rnpdf/files/fpvrn-$shot.png" .
done
```

Expect `FPVRN PASS`. The test checks taps, gaps, page buttons, zoom, 14 flings each way, rapid tab changes and Online. It logs total frame durations, the share over 16.7 ms, p50/p90/p99 and dropped metric reports. Each zoom trace records the scale at each window draw and the time from release or the final animation frame to the first draw with all visible tiles ready. The two PSS samples bracket the flings. They include the app and instrumentation in the same process.

Both readers reuse earlier sharp tiles above the fitted preview while zoom changes. They request a fresh scale after a 120 ms pause, a factor of 1.5 in either direction, or the end of motion. The 512 px detail tiles and previews share a 48 MiB image cache per reader. Two in-flight renders can each use up to 8 MiB of additional pixels.

## iOS

The Swift engine, tiling and scheduling tests can run on macOS with the standalone Command Line Tools via `bash tests/swift.sh`. An optional first argument supplies a URL to the six-page outline fixture.

The following simulator build needs a licensed Xcode, an installed simulator runtime, and CocoaPods. Pod installation prepares an XCFramework with a device arm64 slice and a universal simulator framework. Run `bash tests/framework.sh` to check the bundles.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export CP_HOME_DIR="$tools/cocoapods" CP_CACHE_DIR="$tools/pod-cache" COCOAPODS_DISABLE_STATS=true
cd example/ios
pod install
xcodebuild -workspace PdfExample.xcworkspace -scheme PdfExample -configuration Release \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$tools/derived-data" \
  -jobs 4 ARCHS=arm64 CODE_SIGNING_ALLOWED=NO EXTRA_PACKAGER_ARGS='--max-workers 4' build
```

The release app is under `$tools/derived-data/Build/Products/Release-iphonesimulator/PdfExample.app`. Its bundle identifier is `dev.fpvtest.rnpdf`. The simulator run covered all three documents, coordinate and gap taps, text extraction, navigation, pinch, double tap, zoom buttons and scrolling.
