# Working on @endigo/react-native-pdfview

The Fabric view and the TurboModule are in `src/`, `ios/` and `android/`. They use the Rust engine in
`../flutter_pdfview_rust/rust`, which Flutter uses too.

## Packing

On a Mac with Xcode, curl, Android NDK 28.2.13676358 and Node 22 (22.13 or later), 24 (24.3 or later) or 26 and later:

```sh
npm ci --prefix example --ignore-scripts
npm pack
```

This builds `lib/`, the iOS framework and the Android libraries, so an app that installs the package compiles and downloads nothing for the engine. Metro and Codegen use `src/`. Swift Package Manager checks the SHA-256 of the framework whenever it reads the package.

The engine comes from the GitHub release in `engine/prebuilt.json`, a copy of `../flutter_pdfview_rust/prebuilt.json`. Copy that file and `flutter_pdfview_engine.h` again after an engine release, and update the licenses:

```sh
python3 ../flutter_pdfview_rust/tool/third_party_licenses.py > THIRD_PARTY_LICENSES.txt
```

Downloads are kept in `~/.cache/react-native-pdfview`. Set `PDFVIEW_CACHE_DIR` to change that, and `PDFVIEW_OFFLINE=1` or Gradle's `--offline` to use only what is there.

## Building the engine from source

Install Rust and the targets you need. `PDFVIEW_RUST_DIR` is the absolute path of another copy of the crate.

- iOS: `PDFVIEW_BUILD_FROM_SOURCE=1 npm run prepare:ios`, then `npx react-native spm update` in the app. Repeat both after a change in Rust, and without the variable to go back.
- Android: set `PDFVIEW_BUILD_FROM_SOURCE=1` for Gradle.

## Releasing

Raise `version` in `package.json`, add it to `CHANGELOG.md`, merge, and push the tag `react_native_pdfview-v<version>`. `publish-npm.yml` packs the package, publishes it to npm and creates the GitHub release. A version that is already on npm is not published again and only gets its GitHub release.

npm must know the workflow as a trusted publisher of the package. **It drops a new one after 2 days unless a version is published through it**, so add it right before you push the tag of a new version: in the package's settings on npmjs.com, choose GitHub Actions, `endigo`, `flutter_pdfview`, `publish-npm.yml`, and allow `npm publish`. After that first release it stays valid.

To publish by hand instead, from the merged `main` and before you push the tag: `npm login`, `unset PDFVIEW_BUILD_FROM_SOURCE`, `npm ci --prefix example --ignore-scripts`, `npm pack`, then `npm publish endigo-react-native-pdfview-<version>.tgz`. Add `--tag next` for a beta. npm asks for the second factor in the browser, so run it in an interactive terminal.

## Tests

The example uses React Native 0.89.1, Java 17, Android SDK 37, NDK 28.2.13676358 and an arm64 release APK signed with the local debug key. Its PDF assets come from the Flutter example. The Online and cache screens use a pinned public revision of the same repository.

```sh
(cd example && npm ci --ignore-scripts && npm run typecheck && npm run lint && npm test)
(cd example/android && ./gradlew --max-workers=4 :endigo_react-native-pdfview:testDebugUnitTest \
  :endigo_react-native-pdfview:lintRelease :app:lintRelease :app:assembleRelease :app:assembleReleaseAndroidTest)
bash tests/apk.sh
bash tests/abi.sh
bash tests/swift.sh
SWIFT_TEST_FLAGS="-sanitize=thread -g" bash tests/swift.sh
bash tests/framework.sh
bash tests/spm.sh
(cd example && npx react-native spm update)
(cd example/ios && xcodebuild -project PdfExample.xcodeproj \
  -scheme PdfExample -configuration Release -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/derived -jobs 4 ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build)
```

For the linked example alone, run `npm run prepare:ios` before `spm update` to create the local framework. The host checks need macOS, Xcode and Python 3. The Swift suite starts a loopback HTTP fixture. With the release app installed on a dedicated simulator, run `ruby /absolute/path/to/tests/ui.rb` from a scratch directory with the `xcodeproj` gem available. Then run `xcodebuild -project Check.xcodeproj -scheme Check -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO -jobs 4 test`. The UI tests save screenshots, open a browser, copy sample text and run 300 source replacement cycles.

For the existing Android gesture test, connect one unlocked arm64 Android 8+ device with internet access and run the following from this package.

```sh
out=example/android/app/build/outputs/apk
adb install -r "$out/release/app-release.apk"
adb install -r -t "$out/androidTest/release/app-release-androidTest.apk"
adb shell am instrument -w dev.fpvtest.rnpdf.test/.ReaderInstrumentation
adb logcat -d -s FPVRN:I '*:S'
```

The runner exercises Text, Guide and Online. It checks taps, zoom, flings and rapid switching and logs frame durations, zoom samples, sharpness latency and PSS. The other demos are under More. A reader retains up to 48 MiB of tile pixels and can have two tile renders in flight. Engine, image export, JavaScript and GPU allocations are additional.

`bash tests/install.sh <package.tgz> android` or `ios` installs the packed package in a new React Native app and builds it.
