# react-native-pdfview

A private New Architecture PDF reader for React Native **0.89.0 or later** and React 19.3+. The Fabric view and TurboModule use the same Rust renderer as the Flutter viewer. The package needs no Flutter runtime.

## Install

Install the tarball from the app root. The package has no install script.

```sh
npm install /path/to/react-native-pdfview-0.0.1.tgz
```

**iOS** requires Xcode, Swift Package Manager and iOS 15.1 or the app framework's minimum, whichever is higher. New [React Native 0.89 Community CLI apps](https://reactnative.dev/blog/2026/12/09/react-native-0.89) use SwiftPM by default. Run `npx react-native run-ios`. For a fresh checkout or a direct Xcode build, first run `npx react-native spm update` in the app root, then build the app's `.xcodeproj`. Use React Native's `npx react-native spm add --deintegrate` to migrate an existing app. Autolinking and Codegen handle both native registrations. No scaffolding, framework downloads for the viewer or Xcode project edits are needed.

**Android** requires API 24+, the NDK, Node and curl on macOS or Linux. Set `reactNativeArchitectures=arm64-v8a,armeabi-v7a,x86_64` in `android/gradle.properties` or choose a subset. The engine has no 32-bit x86 build. The library follows the app's AGP 9 built-in Kotlin setting. Gradle downloads the requested engine libraries and compiles the JNI adapter.

### Expo

Use a native build. Expo Go does not include this renderer.

- **SDK 58 is unsupported.** Its [SwiftPM preview](https://expo.dev/changelog/sdk-58) uses React Native 0.88 by default. npm rejects that peer version. Even with React Native 0.89.1 and `experiments.swiftPackageManager: true`, the generated app failed to compile the `sourceURL(for:)` override in AppDelegate.swift.
- **[SDK 59 beta](https://expo.dev/changelog/sdk-59-beta)** worked in the iOS simulator with Expo 59.0.7 and React Native 0.89.0. Set `expo.ios.useCocoaPods` to `false` in app.json and run `npx expo prebuild --platform ios` followed by a native build. SDK 59 no longer uses the experimental flag. No viewer config plugin is needed.

### Building the tarball and engine

Run these commands in this directory on a Mac with Xcode, curl and Node 22 (22.13 or later), 24 (24.3 or later) or 26 and later.

```sh
npm ci --prefix example --ignore-scripts
npm pack
```

The prepack step builds CommonJS and declarations in `lib/` and prepares the iOS XCFramework. Metro and Codegen use `src/`. The tarball is about 10 MB and includes the device arm64 and simulator arm64/x86_64 binaries. SwiftPM checks the prepared slices' SHA-256 digests when it evaluates the manifest. Xcode embeds the framework and the reader's privacy resource.

iOS preparation and Gradle check downloads from [engine 0.6.0](https://github.com/endigo/flutter_pdfview/releases/tag/flutter_pdfview_rust-engine-v0.6.0) against `engine/prebuilt.json` (ABI 5). Set `PDFVIEW_CACHE_DIR` to change the cache root from `~/.cache/react-native-pdfview`. Once the targets are cached, use `PDFVIEW_OFFLINE=1` or Gradle `--offline`. Other dependencies need their own caches.

For **source builds**, install Rust and the matching targets. The default crate is `../flutter_pdfview_rust/rust`. Set `PDFVIEW_RUST_DIR` to its absolute path when preparing an installed package or using another checkout.

- On iOS, install `aarch64-apple-ios`, `aarch64-apple-ios-sim` and `x86_64-apple-ios`. Run `PDFVIEW_BUILD_FROM_SOURCE=1 npm run prepare:ios` in the package directory before resolving Swift packages, or use `PDFVIEW_BUILD_FROM_SOURCE=1 npm pack` to distribute a local build. Repeat preparation after Rust edits. To switch back, run `npm run prepare:ios` with the flag unset. Run `npx react-native spm update` from the app after changing engines.
- On Android, set `PDFVIEW_BUILD_FROM_SOURCE=1` when invoking Gradle and install the Rust targets for the requested ABIs.

## Reader

```tsx
import React, {useRef} from 'react';
import {PdfView, type PdfViewRef} from 'react-native-pdfview';

export function Reader({uri}: {uri: string}) {
  const pdf = useRef<PdfViewRef>(null);
  return (
    <PdfView
      ref={pdf}
      style={{flex: 1}}
      source={{uri, cache: true, headers: {Accept: 'application/pdf'}}}
      initialPage={0}
      horizontal
      enablePaging
      fitPolicy="page"
      spacing={12}
      minZoom={1}
      maxZoom={5}
      onLoad={({pageCount}) => console.log(pageCount)}
      onPageChanged={({page}) => console.log(page)}
      onTap={({page, x, y}) => console.log(page, x, y)}
      onPressLink={link => !link.uri}
      onError={({code, message}) => console.warn(code, message)}
    />
  );
}
```

Pages start at **0**. Coordinates are PDF points measured from the top left of the rotated crop box. Rectangles are `[left, top, right, bottom]`. The view needs a nonzero size.

- The default layout scrolls vertically and fits each page to the width. `horizontal` changes the axis. `rtl` reverses horizontal page order. `enablePaging` reserves at least one viewport per page and settles after a swipe. `fitPolicy` accepts `width`, `height` or `page`. Spacing is in layout units at zoom 1 and scales with the document.
- `page` overrides `initialPage`. The reader samples `initialPage` on open. Setting or changing `page` jumps once. Removing it keeps the current position. The reader scrolls independently between changes. `setPage(index)` clamps to the document and `goToPoint({page, x, y})` reveals a destination.
- `setZoom(value)` animates around the center. Zoom 1 is the fitted size. Double tap zooms around the tap unless `enableDoubleTapZoom={false}`. Defaults are 1–4. The zoom limits, layout, spacing and color can change without reopening the file.
- `colorMode` accepts `light`, `dark` or `system` and takes precedence over `nightMode`. Dark mode uses the engine's luminance inversion. `backgroundColor` changes the space around pages.
- `getOutline()` returns a tree of titles with optional `children`, `page`, `target: [x, y]` or `uri`. `getPageLinks(page)` returns destinations with hit rectangles. Pass a destination to `followLink()` to handle it like a tap. Return `false` from `onPressLink` to veto either kind of link. The callback may return a promise. Only HTTP(S) addresses open externally.

## Sources and lifetime

| Input | Example |
| --- | --- |
| App-readable path, file URI or Android content URI | `source={path}` or `source={{uri}}` |
| Native asset | `source={{asset: 'guide.pdf'}}` or `source="asset:///guide.pdf"` |
| Memory | `source={bytes}` for a Uint8Array, `source={{bytes}}`, `source={{base64}}` or a PDF base64 data URI |
| HTTP(S) GET | `source={{uri, headers: {Authorization: token}, cache: true}}` |

Put assets in Android's `src/main/assets` and Xcode's Copy Bundle Resources. The host needs read permission for content URIs. Prefer a file to large byte arrays because bytes cross the React Native boundary as base64. HTTP depends on the host's transport policy. For HTTP(S) sources on Android add `<uses-permission android:name="android.permission.INTERNET" />` inside the app manifest's `<manifest>` element. Local sources need no internet permission.

Plain strings are always paths or URIs. Only HTTP(S) requests accept headers and caching. Downloads use separate workers and send no ambient cookies. Once a redirect changes scheme, host or effective port, the remaining requests omit custom headers and validators, including on a return to the original origin. A 304 on that part of the chain is an error.

The disk cache is opt-in. A digest of the URL and canonical request headers partitions entries. The reader sends ETag and Last-Modified validators only to the URL that served the PDF. A 304 reuses that exact copy. If another reader replaced it, the request retries without validators. A 200 replaces the file, and a transport failure can use the latest saved copy. HTTP failures such as 401 and 403 surface as errors. Responses marked `no-store` are excluded. A 304 with `no-store` lets the current open finish and removes the saved copy. Up to 16 downloads and 128 MiB are kept in the app cache, which the OS may purge. Cached PDFs are ordinary files. Leave caching off for documents that must not persist or be available offline. Downloads still pass through a temporary file in the app's private storage. If the app is killed at that moment, the first download after a later launch removes the leftover once it is an hour old.

`onLoadProgress` receives `{loaded, total, status}` in bytes. The total can be null. Status is `downloading`, `downloaded`, `validated` or `offline`. Open waits for the complete file. Changing the source or unmounting cancels the transfer and invalidates pending view requests. Work already executing inside the engine may finish before its resources are released. Remount to reload an unchanged source.

Pass `password`, or handle `onPasswordRequired({incorrect})` and call `ref.current?.unlock(password)`. The view retains its snapshot for retries, including an empty password. Without this callback password failures reach `onError`. Errors and rejected queries carry `code` and `message`. Codes include `invalid`, `passwordMissing`, `passwordIncorrect`, `unsupportedEncryption`, `argument`, `tooLarge`, `file`, `network`, `memory`, `link`, `notReady`, `cancelled` and `internal`.

## Text and images

Use the ref after `onLoad` to reuse the open document.

```ts
const outline = await reader.getOutline();
const {text, boxes} = await reader.getPageText(0);
const result = await reader.searchText('chapter', {caseSensitive: false});
reader.nextMatch();
reader.previousMatch();
reader.clearSearch();
const preview = await reader.renderPage(0, {width: 240});
```

- The flat `boxes` array has four coordinates per UTF-16 code unit. A page with no embedded text has no searchable words. There is no OCR.
- Search matches literal text across whitespace runs, including common ligatures. `onSearchResultChanged` receives `{matches, current, truncated}`. Navigation wraps, with index −1 for no matches. A new search or `clearSearch()` cancels the previous search. Results stop after 8 Mi UTF-16 units or 250,000 rectangles and indicate truncation.
- Long press a word, drag either handle within the page and tap Copy. `onTextSelectionChanged` receives `{page, start, end, text, rects}` or null. The end is exclusive. `clearSelection()` dismisses it. `enableCopy={false}` hides Copy and makes `copySelection()` return false. `enableSelection={false}` disables selection. These are UI controls. Apps can still read the text through the API.
- Images are PNG data URIs with pixel dimensions. Use `<Image source={{uri: preview.uri}} style={{width: preview.width, height: preview.height}} />`. Width defaults to 240 and can be 1–2048 pixels. Height is limited to 4096 pixels and the image to 4,194,304 pixels. Set `dark` to override the viewer color for a thumbnail.
- The standalone exports `getPageText(source, page, password?)`, `getPageTextWithPositions(source, page, password?)` and `renderPage(source, page, {width, dark, password}?)` each open a separate snapshot. They return a string, a positioned page and a PNG descriptor respectively.

## Migrating from react-native-pdf

Use a named `PdfView` import. The following mapping covers the [published reader API](https://github.com/wonday/react-native-pdf/blob/master/README.md#configuration).

| Existing usage | react-native-pdfview |
| --- | --- |
| `source={{uri, headers, cache}}` | Same keys. Cache revalidates on each open. Only GET is supported. |
| `bundle-assets://...` or PDF asset ID | Add a native asset and pass `{asset: 'name.pdf'}`. |
| `page={1}`, `setPage(1)` | `page={0}`, `setPage(0)` for the first page. Subtract one from old page numbers. |
| `horizontal`, `enablePaging`, `spacing`, `password` | Same prop names. |
| `enableRTL` | `rtl` with `horizontal`. |
| `fitPolicy={0 / 1 / 2}` | `'width'`, `'height'`, `'page'`, respectively. |
| `scale`, `minScale`, `maxScale` | `setZoom(value)`, `minZoom`, `maxZoom`. |
| `enableDoubleTapZoom` | Same name. |
| `onLoadComplete(count, path, size, table)` | `onLoad({pageCount})`, then `getOutline()`. Private cache paths stay native. |
| `onPageChanged(page, count)` | `onPageChanged({page})`. Keep the count from `onLoad`. |
| `onPageSingleTap(page, x, y)` | `onTap({page, x, y})` in PDF points. |
| `onPressLink(uri)` | `onPressLink({uri, page, target})`. Return false to stop navigation. |
| `onLoadProgress(fraction)` | Compute `loaded / total` when total is positive. |
| `onError(error)` | `onError({code, message})`. |

## Development and verification

The example uses React Native 0.89.1, Java 17, Android SDK 37, NDK 28.2.13676358 and an arm64 release APK signed with the local debug key. Its PDF assets come from the Flutter example. The Online and cache screens use a pinned public revision of the same repository.

```sh
(cd example && npm ci --ignore-scripts && npm run typecheck && npm run lint && npm test)
(cd example/android && ./gradlew --max-workers=4 :react-native-pdfview:testDebugUnitTest \
  :react-native-pdfview:lintRelease :app:lintRelease :app:assembleRelease :app:assembleReleaseAndroidTest)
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
