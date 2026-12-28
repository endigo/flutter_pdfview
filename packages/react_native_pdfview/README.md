# react-native-pdfview

A private New Architecture PDF reader for React Native 0.88+ on Android and iOS. The Fabric view and TurboModule use the same Rust renderer as the Flutter viewer. The package needs no Flutter runtime.

## Install

From this directory run `npm ci --prefix example --ignore-scripts` and then `npm pack`. The prepack step builds CommonJS and TypeScript declarations in `lib/`. Metro uses the source entry for React Native Codegen. Install that tarball in the app with `npm install /path/to/react-native-pdfview-0.0.1.tgz`. Run `pod install` in the app's iOS directory. With Expo SDK 58, run `npx expo prebuild` and build a native app. Autolinking handles both registrations without a config plugin. Expo Go does not include the renderer.

The app build needs Node, curl, and the platform tools. Android requires API 24 or later, an NDK and a macOS or Linux build host. Supported ABIs are arm64-v8a, armeabi-v7a and x86_64. Exclude 32-bit x86 from the app's architectures. On iOS use Xcode and CocoaPods with an app deployment target of at least 15.1 or the React Native minimum, whichever is higher.

Gradle and CocoaPods download the [engine 0.5.0 release](https://github.com/endigo/flutter_pdfview/releases/tag/flutter_pdfview_rust-engine-v0.5.0) and verify SHA-256 against `engine/prebuilt.json`. The included header and manifest allow a packed install outside the Flutter checkout. Gradle compiles a small JNI adapter. Pod installation assembles the device arm64 and simulator arm64/x86_64 frameworks, sets their install names and adds the privacy manifest. CocoaPods embeds the correct framework and signs it as part of a signed app build.

Both platforms share a versioned download cache under `~/.cache/react-native-pdfview`. Set `PDFVIEW_CACHE_DIR` to change its root. After warming it once for the requested targets, use Gradle `--offline` or `PDFVIEW_OFFLINE=1` for the engine. npm, Gradle and CocoaPods also need their own dependencies available offline. Set `reactNativeArchitectures` to the Android ABIs your app needs, for example `arm64-v8a`. With AGP 9 the library follows the app's `android.builtInKotlin` setting.

For a local source build set `PDFVIEW_BUILD_FROM_SOURCE=1` before Gradle or pod installation. By default this uses the adjacent `../flutter_pdfview_rust/rust` crate. Set `PDFVIEW_RUST_DIR` to its absolute path for an external checkout, also passing the path as an Xcode build setting for iOS. Install the matching Rust targets for all three Android architectures or the requested Apple architectures. Reinstall pods when switching modes. The released binaries use ABI 5.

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
(cd example/ios && pod install && xcodebuild -workspace PdfExample.xcworkspace \
  -scheme PdfExample -configuration Release -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/derived -jobs 4 ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build)
```

The host checks need macOS, Xcode and Python 3. The Swift suite starts a loopback HTTP fixture. With the release app installed on a dedicated simulator, run `ruby /absolute/path/to/tests/ui.rb` from a scratch directory with the CocoaPods xcodeproj gem available. Then run `xcodebuild -project Check.xcodeproj -scheme Check -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO -jobs 4 test`. The UI tests save screenshots, open a browser, copy sample text and run 300 source replacement cycles.

For the existing Android gesture test, connect one unlocked arm64 Android 8+ device with internet access and run the following from this package.

```sh
out=example/android/app/build/outputs/apk
adb install -r "$out/release/app-release.apk"
adb install -r -t "$out/androidTest/release/app-release-androidTest.apk"
adb shell am instrument -w dev.fpvtest.rnpdf.test/.ReaderInstrumentation
adb logcat -d -s FPVRN:I '*:S'
```

The runner exercises Text, Guide and Online. It checks taps, zoom, flings and rapid switching and logs frame durations, zoom samples, sharpness latency and PSS. The other demos are under More. A reader retains up to 48 MiB of tile pixels and can have two tile renders in flight. Engine, image export, JavaScript and GPU allocations are additional.
