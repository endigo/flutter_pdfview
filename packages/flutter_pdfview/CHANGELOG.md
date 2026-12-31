## Unreleased

- **Rust engine**: after a double tap, the page is sharp as soon as the zoom animation ends. On an older
  Android phone that takes about 0.3 instead of 0.5 to 0.65 seconds
- **Rust engine**: text whose font is not in the PDF keeps its style, such as Times or bold, when the font
  that replaces it lacks a letter. More of such text shows the right letters
- **Rust engine**: opens documents that need a password only for their attachments, and pages with an empty
  crop box or with a form that draws itself

## 2.11.0

The Rust engine needs much less memory, and adds less to the size of an app. Your code needs no changes.

- **Rust engine**: uses much less memory for scans, large drawings and large files. On an iPhone 15 Pro, the
  whole app needs 222 instead of 313 MB with a page of large drawings, and 229 instead of 288 MB with
  a scan. On Android it also gives memory back while the reader rests
- **Rust engine**: the library is about 15% smaller on 64-bit Android, 14% on iPhones and 13% on the web
- **Rust engine**: the first page starts to draw as soon as the document is open and the view has a size,
  without waiting for the next frame
- **Rust engine**: draws zero-length lines and dashed outlines correctly, and respects hidden layers on
  annotations
- **Rust engine**: opens PDFs with Brotli-compressed content

## 2.10.0

Large online documents show their first pages while they download, and Chinese, Hindi and Thai text shows
without a font in the PDF. Both with the Rust engine.

- **New**: `PdfFonts.register` supplies a font of your app, from an asset, a URL or your own code, for text
  whose font is not in the PDF. It matters most on the web, where such Chinese, Japanese and Korean text
  stays blank and form fields show boxes. A font is loaded only when a document needs it, and one that is
  slow, missing or damaged never keeps a document from opening. See
  [Fonts for other scripts](README.md#fonts-for-other-scripts)
- **New**: `PdfSource.network(url, progressive: true)` shows the pages of a large document while it is still
  downloading, if the server supports range requests. On the web and desktop, and on phones with
  `flutter_pdfview_android_rust` or `flutter_pdfview_ios_rust`; elsewhere the document opens once it is
  downloaded. See [Download progress and caching](README.md#download-progress-and-caching)
- **Rust engine**: pages draw in up to a quarter less time, and turning to the next page is almost instant.
  Older Android phones gain less
- **Rust engine**: Hindi and Thai in form fields and notes are written correctly, with joined letters and
  marks in their places
- **Rust engine on Android**: Hindi in form fields and notes shows on Android 12 and later, instead of boxes
- **Rust engine on iOS**: Chinese text whose font is not in the PDF shows all of its characters

## 2.9.0

More ways to work with a page, and a smaller and faster Rust engine.

- **New**: `PdfDocument.pageText` reads the text of a page with the place of every character. Find a
  word under a tap with `wordAt`, or highlight a part with `rectsOf`. Check `isTextSupported` first
- **New**: `PDFViewController.viewToPage` and `pageToView` convert between points of the view and
  places on a page. Check `isPagePositionSupported()` first
- **New**: `PDFView.selectionActions` adds your own actions to the menu of selected text, after Copy and
  Select all. They also show with `enableCopy: false`
- **New**: `PDFView.pageWidgetsBuilder` places your own Flutter widgets on pages, with the Rust engine:
  on the web and desktop, and on phones with `flutter_pdfview_android_rust` or
  `flutter_pdfview_ios_rust`. Check `PDFView.arePageWidgetsSupported()` first
- All but the widgets also work with the default engines of Android and iOS. On Android, page text and
  selection need Android 15, or Android 11 and later with the PDF system update
- **Rust engine**: search, copy and selection read more documents correctly, such as Arabic and Hebrew
  stored from left to right, bold text that is drawn twice, and text with wide or narrow spacing
- **Rust engine**: vector drawings, long pages of text, pages with many pictures and scans in strips are
  drawn faster, and use less memory. The library is about 13% smaller on 64-bit Android
- **Deprecated**: the `flutter_pdfview_android_pdfium` package. Use `flutter_pdfview_android_rust`, which is
  faster and has a text layer. The PDFium package keeps working with 2.x, but gets no new features. Apps
  for Android 5 and 6 can stay on it. See
  [Moving from the PDFium package](README.md#moving-from-the-pdfium-package)

## 2.8.0

Downloads that stay on the device.

- **New**: `PdfDownloadCache.persistent` keeps downloads after a restart, so that they open without a
  request, or offline. An expired document is checked with the server first, and not downloaded again
  if an `ETag` or `Last-Modified` shows that it is unchanged. It works for `PDFView`, `PdfDocument` and `PdfPageThumbnail`. On the web, documents are kept
  while the page is open
- **New**: `PdfSource.network` has a `cacheKey`, for documents whose URL or headers change, such as
  signed URLs and renewed tokens
- `PdfDownloadCache.clear` returns a `Future` that completes when the files are deleted, apart from
  those of open documents, which go when the document closes
- `PdfDownloadCache` counts the time that a document already spent in a CDN (`Age`), and a slow download
  no longer replaces a newer one
- New dependencies: `path_provider` and `crypto`
- The documentation says that Android apps need the `INTERNET` permission in their main manifest for
  `PdfSource.network`. The example app has it in release builds now

## 2.7.1

- The README links to the [documentation site](https://endigo.github.io/flutter_pdfview/) for every topic
- New in the documentation: how to
  [keep documents after an app restart](https://endigo.github.io/flutter_pdfview/guides/downloads/#keep-documents-after-an-app-restart)
  and how to move from `flutter_cached_pdfview`
- No code changes

## 2.7.0

The Rust engine on iOS, if you want it. PDFKit stays the default there.

- **New iOS engine**: add `flutter_pdfview_ios_rust` to your app to use the viewer of the web, desktop
  and `flutter_pdfview_android_rust` on iOS 13 and later. It is a Flutter widget, so `ColorFiltered`,
  `ShaderMask` and `Opacity` apply to the pages
  ([#213](https://github.com/endigo/flutter_pdfview/issues/213)). It opens documents faster than PDFKit
  and adds about 6 MB to the app. With it, `getScale` and `setScale` are relative to the fitted page, as
  on every other platform
- Requires `flutter_pdfview_rust ^0.1.8`

## 2.6.0

Large documents, and a better Rust renderer on the web, desktop and with
`flutter_pdfview_android_rust`. The default engines of Android and iOS are the same.

- **Large documents**: a large local file stays on disk and needs far less memory. Documents can be
  up to 1 GiB, or 512 MiB on 32-bit Android and the web. If the file changes while it is open,
  `onError` can report that, and `reload()` opens it again
- **Scans** zoom several times faster on Android, and open and jump about twice as fast
- **Form fields, notes and other annotations** that some PDFs store without an appearance are drawn,
  in Latin, Cyrillic, Greek, Arabic, Hebrew, Chinese, Japanese and Korean. The web has no system
  fonts, so letters that no font in the PDF has show as boxes there
- Requires `flutter_pdfview_rust ^0.1.7`

## 2.5.0

Draw pages without a viewer.

- **`PdfDocument`** opens any `PdfSource`, and `render` draws a page, or a part of it with `crop`,
  into an image at the size you choose. Renders can be cancelled, and closing the document cancels
  what is left
- **`PdfPageThumbnail`** shows a page as large as it is laid out. Many of them can share one
  document, also in a fast-scrolling grid
- Not with `flutter_pdfview_android_pdfium`: `PdfDocument.isSupported()` tells, and `open` throws a
  `PdfDocumentException`
- **Android fix**: with the default engine, a document that failed to open, for example with a wrong
  password, kept its connection to Android's PDF service
- **Example app**: a "Page grid" screen that opens the reader at the page you tap
- Requires `flutter_pdfview_platform_interface ^1.5.0` and `flutter_pdfview_rust ^0.1.6`

## 2.4.1

- **Android fix**: with the default engine, a page could stay blank, or have the wrong size on
  Android 9. Pages can also be drawn while a long document is being searched
- With the Rust renderer (web, desktop and `flutter_pdfview_android_rust`), taps no longer wait
  300 ms where a double tap does nothing: for mouse clicks away from text, and for touches with
  `enableDoubleTap: false`. Quick taps there are now each reported
- On desktop systems, also in a browser, `onAnnotationTap` is only called for clicks on the mark
  itself. A click up to 8 points beside it counted too, as it still does on Android and iOS

## 2.4.0

- Show network download progress with `onDownloadProgress` or `loadingBuilder`.
  `errorBuilder` provides a retry callback for failed downloads.
- Reuse completed downloads across viewers with an optional `PdfDownloadCache`.
  The default still releases temporary files when the viewer closes.
- Check search, selection, outline and layout support with `PDFViewController.getCapabilities()`.
- Add `PdfPageScrubber` and `PdfZoomPresets` for use inside a Material surface.
  `PDFViewController.getFitScale()` gives the scale of a fitted page, for zoom
  relative to it. It is 1, except on iOS, where rotating or resizing the view
  changes it.
- Save the last page, personal bookmarks and display preferences with
  `PdfReadingState.toMap()` and restore them with `PdfReadingState.fromMap()`.
  The example reader saves these per bundled book and shows progress as a percentage.
- Requires `flutter_pdfview_platform_interface ^1.4.0` and `flutter_pdfview_rust ^0.1.3`.

## 2.3.0

Highlights and markers on top of the pages.

- **`annotations`** draws `PdfHighlight` and `PdfMarker` on the pages, on every engine. They keep their place when the reader scrolls and zooms, and can change while the document is open. They are kept by your app, not saved in the PDF; `toMap` and `PdfAnnotation.fromMap` store and restore them ([#113](https://github.com/endigo/flutter_pdfview/issues/113))
- **`onAnnotationTap`** reports the mark that was tapped. `onPageTap` is then not called
- **`PDFViewController.getSelectedTextAreas()`** tells where the selected text is, to turn a selection into a highlight. Not with `flutter_pdfview_android_pdfium`, which has no text layer
- **iOS fix**: `getScreenshot` shows rotated and cropped pages as on screen. In dark and sepia mode, their contents were in the wrong place or missing
- **Android fix**: with the default engine, the page redraws as soon as the viewer changes its zoom, such as when it fits the page after a resize, applies `setZoomLimits` or runs `setZoom`. It could stay at the old zoom, or blank, until the next scroll
- **Example app**: a "Highlights and markers" screen
- **Windows on Arm**: desktop apps build for arm64 without Rust, through `flutter_pdfview_rust` 0.1.2
- Depends on `flutter_pdfview_platform_interface ^1.3.0` and `flutter_pdfview_rust ^0.1.2`

## 2.2.0

Two pages side by side, right-to-left reading, sepia pages, contents and tap positions. Existing apps look and behave as before until they use the new options.

- **Two pages**: `pageMode: PdfPageMode.double` shows pages in pairs, and `PdfPageMode.auto` does so while the view is at least 600 logical pixels wide. It follows rotation, folding and resizing, and can change while the document is open ([#89](https://github.com/endigo/flutter_pdfview/issues/89), [#171](https://github.com/endigo/flutter_pdfview/issues/171)). Not with `flutter_pdfview_android_pdfium`. Before iOS 27, pairs change without sliding when paging horizontally
- **Right to left**: `rtl: true` reverses horizontal paging, and the order in a pair ([#237](https://github.com/endigo/flutter_pdfview/issues/237)). On iOS, web, desktop and `flutter_pdfview_android_rust`
- **Sepia**: `colorMode: PdfColorMode.sepia` on every engine. If your app has a `switch` over `PdfColorMode` without a default, add the new value
- **Contents**: `PDFViewController.getOutline()` returns the bookmarks of the document as a tree, and `isOutlineSupported()` tells whether the engine can read them ([#121](https://github.com/endigo/flutter_pdfview/issues/121), [#142](https://github.com/endigo/flutter_pdfview/issues/142)). Not on Android's default engine
- **`onPageTap`** reports the page and the position of a tap in PDF points ([#113](https://github.com/endigo/flutter_pdfview/issues/113))
- **`enableDoubleTap: false`** turns off double-tap zoom ([#294](https://github.com/endigo/flutter_pdfview/issues/294))
- **`animatePageChanges: false`** shows the next page at once when the reader swipes sideways ([#295](https://github.com/endigo/flutter_pdfview/issues/295)). No effect on Android's default engine, which scrolls vertically only
- **iOS fixes**:
  - A double tap zooms again. PDFKit undid the zoom at once
  - Pages are fitted again after the view grows, for example when an iPad is turned to landscape. They came out slightly too large
  - Horizontal paging uses the whole width of a phone in landscape. Pages started beside the notch and were cut off at the other end
  - Pages of different sizes are each fitted when paging horizontally. A narrow page after a wide one was up to twice too large
  - `getScreenshot` draws dark pages as they look on screen. Colorful pages came out light. Screenshots of dark and sepia pages leave out search and selection highlights
- **Android fixes**:
  - `setScale` and `setZoomLimits` keep the middle of the view where it is. Zooming in on page 20 used to show page 8
  - The default engine keeps the page when the view is resized or the device is turned. It could end on another page, or with the pages partly out of view
  - The default engine no longer reports other pages while it opens a document on `defaultPage`
- **README**: how to lay out pages, how the Android engines compare in speed, memory and size, and what to do about "Trying to create a platform view of unregistered type" on Android ([#178](https://github.com/endigo/flutter_pdfview/issues/178))
- **Example app**: display settings and contents in the Reader, and all new options in the Playground
- Depends on `flutter_pdfview_platform_interface ^1.2.0` and `flutter_pdfview_rust ^0.1.1`

## 2.1.1

Example app and documentation only. No changes to the plugin's API or native code.

- **Example app**: two new readers, each with a copyable snippet:
  - **Two-page reader**: two pages side by side on tablets, unfolded phones and wide windows, and one page elsewhere. It keeps clear of a hinge and keeps your place when the device is folded or turned ([#89](https://github.com/endigo/flutter_pdfview/issues/89))
  - **Page flip reader**: drag, tap or use the arrows to turn the pages like a printed book
- **Custom controls** zooms out to 50%, with `minZoom: 0.5`

## 2.1.0

Web, macOS, Windows and Linux support, and the same engine as an option on Android.

- **New platforms**: `PDFView` now works on the web, macOS, Windows and Linux, through the new `flutter_pdfview_rust` package. It is included automatically, and apps do not need Rust. Android and iOS keep their viewers, and the renderer is not added to mobile apps
  - Text search, selection, links, passwords, dark pages, horizontal paging and zoom, with mouse, trackpad, keyboard and touch control
  - `enableAntialiasing`, `useBestQuality`, `enableRenderDuringScale` and `thumbnailRatio` have no effect there, and `getScreenshot` returns an empty string on the web
- **New Android engine**: add `flutter_pdfview_android_rust` to your app to use that renderer on Android 7.0 and later. It has text search, selection, passwords and horizontal paging on all of them, and adds 4–7 MB per CPU architecture. The default engine does not change
- `PdfSource.uri` opens `blob:` URLs on the web, so you can show a file from an `<input type="file">`
- `PdfSource.network` works on the web, where the document is kept in memory. The server must allow your site to read it (CORS)
- macOS apps need the `com.apple.security.network.client` entitlement for `PdfSource.network`
- **Example app**: runs on all six platforms. Find in document now always focuses its search field

## 2.0.1

Example app and documentation only. No changes to the plugin's API or native code.

- **Example app**: three reader showcases built around *A day on the coast*, a five-page picture book in English and Arabic. Each one shows a copyable snippet:
  - **Animated reader**: timed page turns with play and pause, swipe to take over, and tap to hide the controls
  - **Custom controls**: a page slider that previews while you drag and jumps on release, bookmarks, a thumbnail page picker, zoom, and dark pages
  - **RTL reader**: the Arabic edition with right-swipe paging and mirrored controls
- The example app's iOS deployment target is now 15.0. The plugin still supports iOS 13.0
- README: screenshots of the new readers

## 2.0.0

Stable 2.0.0 release, promoting the `2.0.0-beta.1` → `2.0.0-beta.5` series with final polish across Dart, Android, and iOS.

- **Dart & network downloads**:
  - **Breaking change.** Remove `PDFView.fitEachPage` and its constructor argument, deprecated since 1.2.9
  - **Breaking change.** Remove `PDFView.nightMode` and its constructor argument. Use `colorMode: PdfColorMode.dark` for dark pages
  - Cancel in-flight `PdfSource.network` downloads on widget disposal or source change, apply a 30s connection timeout, and use monotonic temp-file IDs
  - Depend on `flutter_pdfview_platform_interface ^1.1.1`
- **Android (`androidx.pdf`)**:
  - Wire `onPageError` via `PdfView.requestFailedListener`
  - Refine `enableSwipe: false` touch interception to allow taps, links, pinch-zoom, and text-selection handle drags while blocking scroll drags
  - Encode `getScreenshot` PNGs off the main thread and replace the output atomically. Fix dark-mode fallback background fill
  - Clamp out-of-bounds `defaultPage`, validate finite `setZoomLimits`, and remove deprecated `android.enableJetifier`
- **iOS (`PDFKit`)**:
  - Stop `PageAlignment.top` from resetting scroll position on layout passes for tall documents, and handle rotated pages in top-edge navigation
  - Keep active search highlights when `enableTextSelection: false`, exclude search-owned selections from `getSelectedText`/`onTextSelectionChanged`, and preserve search highlights across dark-mode rerenders
  - Apply `spacing` accurately for centered and horizontal layouts (including `UIPageViewController.OptionsKey.interPageSpacing`), support runtime `pageFling` updates, handle `NSNull` cleanly in `updateSettings`, and refit mixed-orientation pages on horizontal page turns
  - Validate finite values in `setPosition`/`setScale`/`setZoomLimits`, clamp horizontal `setPosition` and zoom on limit changes, restrict automatic link opening to `http`/`https` schemes, defer initial `onPageChanged`, and fix `getScreenshot` bare-filename check, screen scale, and light-mode page background fill
  - Update `flutter_pdfview.podspec` (`2.0.0`, MIT license, local `:path` source, replace deprecated `VALID_ARCHS`)
- **Docs & example**:
  - Shrink oversized example PDF assets (`demo-landscape.pdf` and `corrupted.pdf`), reducing the published package archive significantly
  - Update READMEs with accurate controller signatures, `material_ui` quick-start import, and Flutter/Dart/AGP requirements

## 2.0.0-beta.5

Fixes pre-2.0.0 stability, layout and copy-control issues on Android and iOS.

- **Android (`androidx.pdf`)**:
  - Wrap `PdfView` in a Material3 `ContextThemeWrapper` (light or dark matching the resolved `colorMode`) when the host `Activity` lacks AppCompat/Material3 attributes, preventing `Snackbar` crashes and broken fast-scroller drawables
  - Fix double-scaling on rotation/resize, clamp zoom when `minZoom`/`maxZoom` or `setZoomLimits` change, preserve `setScale` called before the first load completes, and validate non-positive/non-finite scales
  - Detach `PdfView` before closing `PdfDocument` on `dispose()` and reopen, and recreate `PdfView` when restarting a stalled load (`setPdfDocument(null)` is a no-op in `androidx.pdf`)
  - Prevent `PdfDocument` and temporary-file leaks when an open is cancelled or fails, guard `unlock()` against superseded loads, and defer the initial open by one looper turn so early errors reach Dart
- **iOS (`PDFKit`)**:
  - Move `PDFDocumentDelegate` and dark-mode state into a non-UIKit bridge so PDFKit background tile threads never retain or deallocate `FlutterPDFView`
  - Enforce `enableCopy: false` on iOS 16+ via `PDFDocument.allowsCopying`, `buildMenu(with:)`, `copy(_:)`, and `UIDragInteraction` (restoring only drag interactions disabled by the plugin), and reapply selection/copy settings after `reload()`, `unlock()`, dark-mode rerenders, paging changes, and page turns
  - Fix `FitPolicy.BOTH` in continuous scroll mode to fit both axes instead of width-only, while keeping `scaleFactorForSizeToFit` in non-continuous paging modes
  - Guard unlocking 0-page encrypted PDFs against an uncaught `NSRangeException` and avoid caching stale `pageCount` values

## 2.0.0-beta.4

No API or behavior changes since `2.0.0-beta.3`; this release removes dead code.

- Android and iOS: removed native code that could never run, including the fallback that read
  the deprecated `nightMode` key when `colorMode` was missing. `PDFView` has always sent
  `colorMode`, so `nightMode:` keeps working as before
- Android and iOS: merged duplicated viewport-restore, fit-scale and color-filter code into
  shared helpers
- Android: removed a comment-only `proguard-rules.pro`, an unused instrumentation runner and an
  old-AGP `namespace` guard from `build.gradle`
- iOS: the podspec no longer lists `armv7`, which iOS 13 does not support
- The example app no longer depends on `cupertino_icons`
- Trimmed the test suites to tests that each catch a specific bug

## 2.0.0-beta.3

Resolves the pub.dev static-analysis finding: `package:flutter/material.dart` is deprecated in
Flutter 3.50.

- **BREAKING (build)**: minimum Flutter 3.44.0 / Dart 3.12.0. The plugin now depends on
  [`material_ui`](https://pub.dev/packages/material_ui) instead of `package:flutter/material.dart`,
  which Flutter 3.50 deprecates
- `PdfColorMode.system` follows the `Theme` from `package:material_ui`. In an app that still builds
  its `MaterialApp` from `package:flutter/material.dart`, that `Theme` is a different type, so
  `system` follows the platform brightness instead of the app's `themeMode`; pass
  `PdfColorMode.light` / `PdfColorMode.dark` explicitly, or migrate the app to `material_ui`. On
  Dart 3.13 or later, `dart fix --apply --code=migrate_design_widgets` does it; on Dart 3.12, add
  the `material_ui` dependency and replace `package:flutter/material.dart` imports with
  `package:material_ui/material_ui.dart` by hand
- The example app and tests import `package:material_ui`

## 2.0.0-beta.2

No API or native changes since `2.0.0-beta.1`; this release refreshes what pub.dev shows.

- The example app is now a feature showcase: a complete reader (page slider, go to page, zoom,
  page colors, fit modes, find in document, password prompt, error screen), every `PdfSource`
  with copyable code, and a playground with every option, a log of every callback and the
  generated `PDFView(...)` code
- README: iOS and Android screenshots, and a guide to the example app
- CI now builds the plugin for the iOS simulator and runs the integration tests against PDFKit,
  alongside the Android emulator runs for both engines

## 2.0.0-beta.1

First 2.0.0 pre-release. It ships the whole `1.5.0-beta.1` → `1.5.0-beta.12` line, plus the new
text layer, under a new major version, because a few defaults and behaviours change for apps
upgrading from `1.4.5`.
Pre-releases are not picked up by a `^` constraint; pin `flutter_pdfview: 2.0.0-beta.1` to try it.

### Breaking changes

- **BREAKING**: `PDFView.colorMode` defaults to `PdfColorMode.system`, so pages follow the app's
  theme. An app with a dark theme now shows inverted (dark) pages where `1.4.5` always rendered
  them light. Pass `colorMode: PdfColorMode.light` to keep the old look. `nightMode` still works
  but is deprecated in favour of `colorMode`
  ([#215](https://github.com/endigo/flutter_pdfview/issues/215),
  [#138](https://github.com/endigo/flutter_pdfview/issues/138))
- **BREAKING (iOS)**: settings changed when `PDFView` is rebuilt (`enableSwipe`, `colorMode`,
  `backgroundColor`, `password`, `minZoom` / `maxZoom`, `pageAlignment`,
  `preventLinkNavigation`) are now applied on iOS. `1.4.5` silently ignored them there; Android
  already applied them
- **BREAKING (Android)**: the default Android engine is now Android's own PDF renderer through
  Jetpack `androidx.pdf`, replacing AndroidPdfViewer/PDFium. Apps no longer bundle PDFium and gain
  the text layer on Android, but the app must set `minSdkVersion 28` (Android 9) and
  `compileSdkExtension 19`, pages scroll vertically only (`swipeHorizontal`, `pageFling`,
  `pageSnap` are ignored), and the PDFium-specific `enableAntialiasing`, `useBestQuality`,
  `enableRenderDuringScale`, `thumbnailRatio` and `setPage(withAnimation:)` have no effect. Apps
  that need horizontal paging, Android 5.0–8.1, or password-protected PDFs on Android 9–10 (the
  default engine opens those from Android 15, or 11+ with the PDF system update, and otherwise
  reports an explanatory `onError`) add the new opt-in
  `flutter_pdfview_android_pdfium` package, which keeps the 1.x engine unchanged
- **BREAKING (build)**: the Android plugin is written in Kotlin (Kotlin Gradle plugin 2.0.0,
  JVM 17) and the iOS plugin in Swift 5.9. Public Dart API, import path and the registered
  native class names are unchanged

### Document sources

- New `PDFView.source` takes a `PdfSource`, so the common cases need no copying:
  - `PdfSource.asset('assets/manual.pdf')` opens a Flutter asset natively, from the app bundle on
    iOS (no copy) and the APK on Android, without its bytes passing through Dart
  - `PdfSource.network(url, headers: ...)` downloads to a temporary file first, shows the new
    `PDFView.placeholder` meanwhile, reports failures (including non-2xx statuses) through
    `onError`, and deletes the file when the view goes away
  - `PdfSource.uri(uri)` opens `file:` URIs everywhere and `content:` URIs on Android (the
    system file picker, other apps' providers)
  - `PdfSource.file(path)` and `PdfSource.bytes(data)` match the existing `filePath` / `pdfData`
- `filePath` and `pdfData` keep working unchanged. Sources compare by value: rebuilding with an
  equal source keeps the document open; a different one loads the new document
- A missing asset reports `onError` with "Asset not found: …" on every engine
- Adds `example/integration_test/sources_test.dart` and a "Document sources" example screen

### Text layer

- Add the **text layer**: find-in-document
  ([#137](https://github.com/endigo/flutter_pdfview/issues/137)), text selection
  ([#285](https://github.com/endigo/flutter_pdfview/issues/285)) and the ability to stop text
  being copied out ([#108](https://github.com/endigo/flutter_pdfview/issues/108))
- New on `PDFViewController`: `searchText`, `nextMatch`, `previousMatch`, `setCurrentMatch`,
  `clearSearch`, `getSelectedText`, `clearSelection`, and `isTextLayerSupported`
- New on `PDFView`: `enableTextSelection` and `enableCopy` (both default `true`, both update at
  runtime without remounting), plus the `onTextSelectionChanged` and `onSearchResultChanged`
  callbacks
- **iOS**: implemented on PDFKit — `findString` with every match highlighted, the active one
  scrolled into view, wrapping navigation, and an edit menu that drops copy / share / look-up
  when `enableCopy` is `false`
- **Android**: implemented on `androidx.pdf` for Android 15+, and Android 11+ with the PDF system
  update (SDK extension 13); `isTextLayerSupported()` is `false` on Android 9–10, where the
  renderer cannot search — `searchDocument` with every match highlighted and
  the active one scrolled into view, wrapping navigation, `PdfView` selection reported through
  `onTextSelectionChanged`, and `enableCopy: false` removing Copy, Copy link and smart actions
  from the selection menu. The renderer searches case-insensitively; `caseSensitive: true`
  filters hits against the page text
- **`flutter_pdfview_android_pdfium`** has no text layer (AndroidPdfViewer's `PdfiumCore` binds
  none of Pdfium's `FPDFText_*` API). There the query methods **throw `UnsupportedError`** rather
  than returning an empty list, which would read as "no matches". Check `isTextLayerSupported()`
  before offering search or selection UI
- Adds `example/integration_test/text_layer_test.dart`, which drives the real native viewer, and
  a deterministic text fixture (`scripts/make_text_pdf.py`)
- Example app: **Search Text in PDF** home action + `TextSearchScreen` (gate on
  `isTextLayerSupported`, search/next/prev, selection and copy chips)
- Docs: package README text-layer section and controller table, platform-interface README
  contract, `Claude.md` features/testing notes, `example/README.md` demo map
- Depends on `flutter_pdfview_platform_interface` ^1.1.0

### Fixes since `1.5.0-beta.12`

- Android: apps on Flutter 3.50's default template (AGP 9 with `android.builtInKotlin=false`)
  failed to build with "Could not find method kotlin()": the plugin skipped the Kotlin Gradle
  plugin on AGP 9, and Flutter, matching the plugin's `apply plugin: 'kotlin-android'` text,
  skipped it too. The plugin now applies it whenever built-in Kotlin is off

- Settings changed while the native view was still being created are no longer dropped: they are
  sent once the view exists
- Android: a `setPage` call still queued when the view is disposed now completes with `false`
  instead of never completing
- Android: a runtime `minZoom` above `maxZoom` is clamped the same way as at creation
- iOS: `reload()` can no longer leave the document hidden when the fit scale is not ready yet. As
  in `1.4.5`, it fires no render callbacks
- iOS: `onTap` no longer fires for the tap that stops a scroll, nor twice for a double-tap zoom
- iOS: the `getScreenshot` fallback respects zoom, scroll offset and page rotation
- iOS: `PDFView.password` cleared back to `null` at runtime keeps the document open (Android
  reopens it); documented on `PDFView.password`
- Equal `pdfData` passed as a new `Uint8List` is compared byte for byte instead of hashed twice
  per rebuild

Everything in `1.5.0-beta.1` → `1.5.0-beta.12` below is included. Feedback is welcome in
[#351](https://github.com/endigo/flutter_pdfview/issues/351).

## 1.5.0-beta.12

- Add optional `withAnimation` to `PDFViewController.setPage` ([#251](https://github.com/endigo/flutter_pdfview/pull/251)):
  Android animates via `jumpTo(page, withAnimation)`; iOS ignores the flag (PDFKit has no
  equivalent). Defaults to `false`, so existing callers keep the previous instant jump
- Add optional `PDFView.spacing` ([#335](https://github.com/endigo/flutter_pdfview/pull/335)): gap
  between pages when `autoSpacing` is true (dp on Android, points on iOS). `null` preserves
  historical platform defaults and top-alignment gaps from beta.8
- Depends on `flutter_pdfview_platform_interface` ^1.0.1
- Includes everything in `1.5.0-beta.11`

## 1.5.0-beta.11

- Split the plugin into a federated structure. The shared value types, the settings/creation-param
  wire format and the method-channel plumbing now live in the new
  [`flutter_pdfview_platform_interface`](https://pub.dev/packages/flutter_pdfview_platform_interface)
  package, and `PDFView` reaches the native views through `FlutterPdfViewPlatform.instance`
- **No public API changes and no changes to the native code.** `PDFView`, `PDFViewController`,
  every callback, `FitPolicy`, `PageAlignment`, `PdfColorMode` and `PDFPasswordFailure` keep the
  same names, semantics and import path — the value types are re-exported from
  `package:flutter_pdfview/flutter_pdfview.dart`, so app code needs no changes. The platform-view
  type and the per-view method channel are unchanged, so existing native implementations keep
  working. The full 1.5.0-beta.10 Dart test suite passes unmodified
- Adding a platform (web, macOS, Windows) no longer requires touching this package: an
  implementation extends `FlutterPdfViewPlatform` and registers itself
- The repository is now a Melos + Dart pub workspaces monorepo; the published package moved to
  `packages/flutter_pdfview/`
- **iOS**: declare the `FlutterFramework` dependency in `Package.swift`, which Flutter 3.44+
  requires plugins to do explicitly instead of inheriting it from the generated Runner package.
  This clears the "missing a dependency on FlutterFramework" warning printed on every
  `flutter pub get` and Swift Package Manager build
- **Android**: prepare for [Built-in Kotlin](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-plugin-authors).
  AGP 9 compiles Kotlin itself and Flutter fails the build of any app whose plugins also apply the
  Kotlin Gradle Plugin, so `kotlin-android` is now applied only on AGP 8, and `kotlinOptions` is
  replaced by the `kotlin { compilerOptions { jvmTarget } }` form that both toolchains understand.
  Apps on AGP 8 are unaffected; apps on AGP 9 no longer fail because of this plugin. The KGP
  warning itself only disappears once your app is on AGP 9 with `android.builtInKotlin=true`
- Includes everything in `1.5.0-beta.10`

## 1.5.0-beta.10

- Fix [#274](https://github.com/endigo/flutter_pdfview/issues/274): password-protected documents can
  now be unlocked from the app instead of leaving a blank view. New `onPasswordRequired` callback
  reports whether the document needs a password or was given the wrong one, and the new
  `PDFViewController.unlock(password)` — or simply rebuilding `PDFView` with a new `password` —
  reopens the document in place, so a wrong password can be retried without recreating the view
- iOS: an encrypted document no longer skips the scroll-view/page setup it needs, so a document
  unlocked after the prompt renders and navigates like any other; `getPageCount()` no longer returns
  null between the render callback and the first layout pass
- Add end-to-end tests (`example/integration_test/`) that drive the real native viewers against an
  encrypted document, plus Dart and Android unit coverage for the new API
- Includes everything in `1.5.0-beta.9`

## 1.5.0-beta.9

- Fix [#215](https://github.com/endigo/flutter_pdfview/issues/215): night mode used a naive
  channel invert that turned photos into negatives. Dark mode now uses a luminance-preserving
  inversion on both platforms so white↔black while hue is kept
  ([#348](https://github.com/endigo/flutter_pdfview/pull/348), [#349](https://github.com/endigo/flutter_pdfview/pull/349), [#350](https://github.com/endigo/flutter_pdfview/pull/350))
- Fix [#138](https://github.com/endigo/flutter_pdfview/issues/138): iOS dark mode via `FPVThemedPage`
- **Android**: `colorMode` via hardware-layer `ColorMatrixColorFilter` (replacing `setNightMode`);
  gutters use matrix-compensated background; screenshots use `saveLayer` for theme-correct captures
- **Dart**: add `PdfColorMode` (`light` / `dark` / `system`) and `PDFView.colorMode` (default
  `system`); deprecate `nightMode` (still honored when `colorMode` is left at `system`)
- Runtime updates include `colorMode` and `backgroundColor` without remounting; iOS `onUpdateSettings`
  is now live for color, background, swipe, zoom limits, and link navigation
- Includes everything in `1.5.0-beta.8`

## 1.5.0-beta.8

- Add `PageAlignment` (`center` default, `top`) so short / single-page documents can pin to the top of
  the viewport instead of being vertically centered ([#250](https://github.com/endigo/flutter_pdfview/issues/250),
  [#272](https://github.com/endigo/flutter_pdfview/issues/272), [#358](https://github.com/endigo/flutter_pdfview/pull/358));
  iOS page-break margins put free space below the page when top-aligned
- Fix Android `setPage` / `jumpTo` leaving pages left-aligned on the secondary axis — re-center
  horizontally after page changes ([#197](https://github.com/endigo/flutter_pdfview/issues/197))
- Includes everything in `1.5.0-beta.7`

## 1.5.0-beta.7

- Improve Android/iOS render quality defaults for [#158](https://github.com/endigo/flutter_pdfview/issues/158)
  ([#357](https://github.com/endigo/flutter_pdfview/pull/357)):
  density-aware page-part cache, apply Dart’s `thumbnailRatio` 0.8 when the param is omitted
  (AndroidPdfViewer’s static default is 0.3), keep `useBestQuality` /
  `enableAntialiasing` / `enableRenderDuringScale` true when params are missing, pin iOS
  `contentScaleFactor` to the screen scale, and document quality knobs + hard Pdfium limits in the README
- Includes everything in `1.5.0-beta.6`

## 1.5.0-beta.6

- Fix [#175](https://github.com/endigo/flutter_pdfview/issues/175): `getScreenshot` no longer returns a
  white image under hybrid composition. Android captures via `PixelCopy` (with a software-layer
  `View.draw` fallback); iOS rasterizes the PDFKit layer and falls back to drawing the current
  `PDFPage` (drawing-cache / hierarchy snapshots are avoided on both platforms)
  ([#356](https://github.com/endigo/flutter_pdfview/pull/356))
- Includes everything in `1.5.0-beta.5`

## 1.5.0-beta.5

- Fix load flash / first-layout size / iOS blank open ([#355](https://github.com/endigo/flutter_pdfview/pull/355)):
  - [#40](https://github.com/endigo/flutter_pdfview/issues/40): keep the native view hidden until the
    first successful render/fit so transitions do not flash an empty or mid-load surface
  - [#127](https://github.com/endigo/flutter_pdfview/issues/127): harden first layout fit — defer
    document open until a non-zero size, re-fit when the platform view settles after the first paint
  - [#190](https://github.com/endigo/flutter_pdfview/issues/190): iOS defers `PDFDocument` open until
    usable bounds, reports missing/unreadable/corrupt/empty documents via `onError`, and forces a
    layout pass after attach so the PDF is not stuck blank until background/foreground
- Includes everything in `1.5.0-beta.4`

## 1.5.0-beta.4

- Document Android AcroForm / fillable form field rendering limits: Pdfium paints `/AP` appearance
  streams and does not regenerate them like Adobe; producer workarounds for broken appearances
  ([#303](https://github.com/endigo/flutter_pdfview/issues/303), [#354](https://github.com/endigo/flutter_pdfview/pull/354))
- Includes everything in `1.5.0-beta.3`

## 1.5.0-beta.3

- Add first-class `onTap` callback (Dart + Android + iOS) so single taps are reported from the
  native PDF view; prefer this over `gestureRecognizers` + `TapGestureRecognizer`
  ([#133](https://github.com/endigo/flutter_pdfview/issues/133), [#353](https://github.com/endigo/flutter_pdfview/pull/353))
- Includes everything in `1.5.0-beta.2`

## 1.5.0-beta.2

- Document iOS platform-view composition limits for `ColorFiltered` / `ShaderMask` / `BackdropFilter` over `PDFView`, with official Flutter evidence and workarounds ([#213](https://github.com/endigo/flutter_pdfview/issues/213), [#352](https://github.com/endigo/flutter_pdfview/pull/352))
- Includes everything in `1.5.0-beta.1`

## 1.5.0-beta.1

Native language migration on both platforms. Includes everything in `1.4.5`.
- **Android**: migrate the plugin implementation from Java to Kotlin (KGP 2.0.0, JVM target 17).
  Behavior verified by the existing 64-test native suite running against the Kotlin sources unchanged
- **iOS**: migrate the plugin implementation from Objective-C to Swift 5.9. The registered
  `FLTPDFViewFlutterPlugin` class name is preserved, `NSException` guards around PDFKit are kept via a
  small Objective-C shim target, and scroll observation moved to block-based KVO. Verified on both
  Swift Package Manager and CocoaPods (`pod lib lint`, dynamic + static)
- Fix a platform-view remount race: late creation callbacks from a disposed or remounted view can no
  longer complete the new controller with a stale instance
- Harden iOS `setZoomLimits` and align the podspec `swift_version`
- No public Dart API changes

## 1.4.5

Stable release of the `1.4.5-beta.1` → `1.4.5-beta.5` line; no code changes since `1.4.5-beta.5`.

Highlights since `1.4.4` (see the beta sections below for the full list):

- **BREAKING**: minimum Flutter 3.32.0 / Dart 3.8.0
- **BREAKING**: Android platform views now use true hybrid composition (`initExpensiveAndroidView`) — fixes surface lock [#263](https://github.com/endigo/flutter_pdfview/issues/263), `EGL_NO_DISPLAY` crash [#280](https://github.com/endigo/flutter_pdfview/issues/280), blanking on rotation [#9](https://github.com/endigo/flutter_pdfview/issues/9) / dialogs [#182](https://github.com/endigo/flutter_pdfview/issues/182) / load [#298](https://github.com/endigo/flutter_pdfview/issues/298), and GPU glitches [#306](https://github.com/endigo/flutter_pdfview/issues/306)
- **BREAKING**: Android external PDF links only auto-launch `http`/`https`; other schemes are reported through `onLinkHandler` instead
- iOS: `fitPolicy` (WIDTH / HEIGHT / BOTH) implemented for Android parity, page fit decoupled from `autoSpacing` [#150](https://github.com/endigo/flutter_pdfview/issues/150), `onError` on bad passwords/documents [#211](https://github.com/endigo/flutter_pdfview/issues/211), white background and continuous scrolling [#204](https://github.com/endigo/flutter_pdfview/issues/204), Privacy Manifest [#271](https://github.com/endigo/flutter_pdfview/issues/271)
- Android: Java 17 toolchain [#334](https://github.com/endigo/flutter_pdfview/issues/334), dispose/memory-leak fixes [#261](https://github.com/endigo/flutter_pdfview/issues/261), absolute-path loading [#266](https://github.com/endigo/flutter_pdfview/issues/266), `libc++_shared.so` packaging [#287](https://github.com/endigo/flutter_pdfview/issues/287)
- New API: `minZoom` / `maxZoom` [#296](https://github.com/endigo/flutter_pdfview/issues/296), `showScrollIndicators` [#337](https://github.com/endigo/flutter_pdfview/issues/337), `onLoadComplete` / `onDraw`, `getCurrentPageSize()`, `getScreenshot()`, `getPosition()` / `setPosition()`, `getScale()` / `setScale()`, `reload()`, `setZoomLimits()` [#333](https://github.com/endigo/flutter_pdfview/pull/333)
- Document remount when `filePath` / `pdfData` changes [#181](https://github.com/endigo/flutter_pdfview/issues/181)

### Migration from 1.4.4

1. Raise your app to Flutter ≥ 3.32 and Dart ≥ 3.8.
2. Android PDF views now use expensive hybrid composition (true platform views); re-check layout and gesture behavior if you embed `PDFView` in complex widget trees.
3. Non-`http(s)` PDF links no longer auto-open — handle them yourself in `onLinkHandler`.

## 1.4.5-beta.5

- Fix [#150](https://github.com/endigo/flutter_pdfview/issues/150): iOS initial page fit no longer depends on `autoSpacing` (spacing vs zoom decoupled); re-fit after placeholder→real bounds and on rotation while preserving user zoom
- Implement `fitPolicy` (WIDTH / HEIGHT / BOTH) on iOS for parity with Android (iOS previously ignored the flag and always auto-fit the full page; default `FitPolicy.WIDTH` now matches Android)
- Add regression tests for [#150](https://github.com/endigo/flutter_pdfview/issues/150) creation-param independence (Dart iOS/Android + Android Robolectric) and iOS fit-scale formula oracle
- Make standalone Android unit tests runnable: `compileOnly` Flutter embedding jar, fix `android/settings.gradle`, add `scripts/run_android_unit_tests.sh`

## 1.4.5-beta.4

- **BREAKING**: Raise minimum Flutter version to 3.32.0 and Dart SDK to 3.8.0 (aligns with `flutter_lints` 6 and `formatter.page_width`)
- **Android**: switch platform views from texture hybrid composition (`initSurfaceAndroidView`) to true hybrid composition (`initExpensiveAndroidView`) — fixes `Surface was already locked!` [#263](https://github.com/endigo/flutter_pdfview/issues/263), `EGL_NO_DISPLAY` quick-open crash [#280](https://github.com/endigo/flutter_pdfview/issues/280), blank on rotation [#9](https://github.com/endigo/flutter_pdfview/issues/9), blank after dialogs [#182](https://github.com/endigo/flutter_pdfview/issues/182), blank on load [#298](https://github.com/endigo/flutter_pdfview/issues/298), and GPU glitches [#306](https://github.com/endigo/flutter_pdfview/issues/306)
- Fix Android layout direction to follow ambient `Directionality` (was hardcoded RTL)
- Fix #181: remount platform view when `filePath` / `pdfData` changes so a new PDF can load
- Fix #261: release Pdfium/PDFKit resources on dispose (Android recycle race + iOS observers/document/channel)
- Restrict Android external PDF link auto-launch to `http`/`https` (avoids `file://` crashes and unsafe schemes); still reports all schemes via `onLinkHandler`
- Serialize concurrent `setPosition`/`setScale` through a queue for any number of overlapping callers; null platform replies return `false`
- Compare `pdfData` via cached digests instead of a full per-byte scan on every rebuild
- Fix #268: avoid NaN CoreGraphics errors by initializing iOS `PDFView` with a non-zero frame
- Fix #204: iOS white background (not grey) and continuous vertical page scroll parity with Android
- Fix #266: load absolute filesystem paths via `fromFile` on Android (No content provider)
- Fix #287: `pickFirst` packaging for `libc++_shared.so` native merge conflicts
- Defer Android PDF load until the view has non-zero size; safer dispose before surface draw races
- Propagate `nightMode` setting updates to native Android view
- Document `EagerGestureRecognizer` for PDFView inside scrollables [#265](https://github.com/endigo/flutter_pdfview/issues/265)
- Fix Android external PDF links silently failing on API 30+ package visibility (`resolveActivity` pre-check)
- Fix controller deadlock: a failed `setPosition`/`setScale` call permanently hung all later position/scale calls
- Fix iOS silently showing a blank view for wrong/missing passwords — now fires `onError` (parity with Android)
- Fix iOS `getCurrentPage`/`onPageChanged` reporting a garbage index (`NSNotFound`) before a page is loaded
- Validate `thumbnailRatio` to (0, 1] (Dart assert + Android clamp) — out-of-range values crashed rendering
- Restructure Dart library into `lib/src/` part files; public API unchanged
- Adopt `flutter_lints` 6.0 with zero analyzer issues; dartdoc for the entire public API
- Expand unit tests: controller method channel, native→Dart callbacks, document remount, creation settings
- Add 64 Android native unit tests (Robolectric/JUnit): URI handling, param parsing, link handler, thumbnail clamp
- Replace broken example widget test with home-screen / PDFScreen chrome coverage
- Fix Android `setPage` resolving before the jump executes; reload pages when `nightMode` changes; handle unescaped `file:` URIs on iOS

## 1.4.5-beta.3

- Fixed issue #337: Added showScrollIndicators option to control native scroll indicator visibility.

## 1.4.5-beta.2

- Fix iOS PDF view reporting not ready when it is on initial load
- Add `minZoom` and `maxZoom` to the README.md
- Fix Android memory leak by recycling `PDFView` on dispose

## 1.4.5-beta.1

- Upgrade Java source/target compatibility from 1.8 to 17 [#334](https://github.com/endigo/flutter_pdfview/issues/334)
- Add iOS Privacy Manifest (PrivacyInfo.xcprivacy) [#271](https://github.com/endigo/flutter_pdfview/issues/271)
- Fix iOS `onError` callback not firing for invalid documents [#211](https://github.com/endigo/flutter_pdfview/issues/211)
- Fix iOS `onPageChanged` not triggered on first load [#66](https://github.com/endigo/flutter_pdfview/issues/66)
- Fix iOS landscape PDF wrong initial zoom by preserving user-configured max scale factor [#247](https://github.com/endigo/flutter_pdfview/issues/247)
- Add configurable `maxZoom` and `minZoom` parameters [#296](https://github.com/endigo/flutter_pdfview/issues/296)
- **BREAKING**: Raise minimum Flutter version to 3.27.0 and Dart SDK to 3.6.0
- Migrate `backgroundColor` serialization from deprecated `Color.value` to `Color.toARGB32()`
- Update iOS deployment target to 13.0 in podspec and Package.swift (aligns with Flutter's own iOS 13.0+ requirement)
- Fix example app build error with undefined `nightModeBackgroundColor` parameter
- Add `onLoadComplete` callback triggered when the PDFView has loaded its document [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `onDraw` callback triggered on each draw within the PDFView [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `getCurrentPageSize()` controller method returning width and height of the loaded page [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `getScreenshot(String fileName)` controller method to save a PNG of the PDFView contents [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `getPosition()` and `setPosition(Offset position)` controller methods for the PDF top-left offset [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `getScale()` and `setScale(double scale)` controller methods for PDF zoom [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `reload()` controller method to reload the PDF document [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add `setZoomLimits(double minZoom, double midZoom, double maxZoom)` controller method [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Add safe unboxing and completers for get/set viewport position to avoid contention and race conditions [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Upgrade AndroidPdfViewer to 3.2.8 [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder
- Fix deprecated color `.value` usage [#333](https://github.com/endigo/flutter_pdfview/pull/333) @JaseElder

## 1.4.4

- Fixes an Android rendering [#330](https://github.com/endigo/flutter_pdfview/pull/330) @TimelessLin

## 1.4.3

- Stable Android 16KB page size support
- Fix iPad scroll direction crash issue [#325](https://github.com/endigo/flutter_pdfview/issues/325)
  - Add defensive scroll view configuration for iPad devices
  - Implement gesture conflict resolution to prevent "Failed to determine navigation direction for scroll" errors
  - Add safe layout updates during scrolling animations
  - Use more conservative scroll settings on iPad to improve compatibility
- Add iPad Safe Mode example in demo app for recommended PDF configurations on iPad

## 1.4.2-beta.1

- Add Android 16KB page size support [#321](https://github.com/endigo/flutter_pdfview/pull/321) @opsenes
- Update Android PDF viewer library to `io.github.oothp:android-pdf-viewer:3.2.0-beta05`
- Upgrade Android Gradle Plugin to 8.11.1
- Upgrade Gradle wrapper to 8.14.3
- Enable AndroidX support

## 1.4.1+1

- Revert `.toARGB32()` to depricated `.value`

## 1.4.1

- Fixed memory leak on iOS [#315](https://github.com/endigo/flutter_pdfview/pull/315) @flbaue

## 1.4.0+1

- Add error handling on background color in iOS

## 1.4.0

- Add support for Swift Package Manager

## 1.3.4

- Add support for background color [278](https://github.com/endigo/flutter_pdfview/pull/278) @bobbybun

## 1.3.3

- hotfix: Crash on iOS 18

## 1.3.2

- build.gradle namespace [#253](https://github.com/endigo/flutter_pdfview/pull/253) @DrBu7cher
-

## 1.3.1

- Upgrade compileSdkVersion to 33
- Upgrade sdk

## 1.3.0

- Upgrade android-pdf-viewer to beta.3

## 1.2.9

- Deprecate `fitEachPage`

## 1.2.8

- Add documentation on properties

## 1.2.7

- Downgrade android-pdf-viewer from beta.3 to beta.2
- Upgrade Gradle to 7.3.0

## 1.2.6

- Fixed defaultPage not working on iOS [#227](https://github.com/endigo/flutter_pdfview/pull/227) @wmatusiak

## 1.2.5

- Fixed invalid frame of PDFView on IOS [#201](https://github.com/endigo/flutter_pdfview/pull/201) @wmatusiak

## 1.2.4

- Change dependency for AndroidPdfViewer [#202](https://github.com/endigo/flutter_pdfview/pull/202) @oorfalimak

## 1.2.3

- Fixed the Initial Zoom bug in IOS [#192](https://github.com/endigo/flutter_pdfview/pull/192) @moazelsawaf

## 1.2.2

- Updated onDoubleTap on ios [#174](https://github.com/endigo/flutter_pdfview/pull/174) @The-Redhat

## 1.2.1

- Updated dependencies to be newest with latest flutter version.
- Update minimal version of flutter to 2.2.0
- Updated compileSdkVersion in Android gradle to 30 because in future new apps on Google Play will have to set at least compile version to 30
- Updated README [#148](https://github.com/endigo/flutter_pdfview/pull/148) @PcolBP

## 1.2.0

- Migration Android V2 Embedding & jCenter to mavenCentral [#147](https://github.com/endigo/flutter_pdfview/pull/147) @PcolBP

## 1.1.0

- Migrate to nullsafety, add compatible to Flutter 2.0 [#130](https://github.com/endigo/flutter_pdfview/pull/130) @stijnie2210

## 1.0.4

- Add support for reading PDF from byte data [#122](https://github.com/endigo/flutter_pdfview/pull/120) @tvh, @deakjahn

## 1.0.3+8

- Fixed setPage return value from int to bool on iOS [#120](https://github.com/endigo/flutter_pdfview/pull/120) @daisuke310vvv

## 1.0.3+7

- Fixed setPage return value from int to bool on iOS [#118](https://github.com/endigo/flutter_pdfview/pull/118) @daisuke310vvv

## 1.0.3+6

- Upgrade Android SDK version to 29 [#114](https://github.com/endigo/flutter_pdfview/pull/114) @miguelslemos

## 1.0.3+5

- iOS proper scaling for PDF with pages on landscape-orientation [#104](https://github.com/endigo/flutter_pdfview/pull/104) @andresath

## 1.0.3+4

- Enable annotation on android [#103](https://github.com/endigo/flutter_pdfview/pull/103) @soul

## 1.0.3+3

- Remove print statement [#95](https://github.com/endigo/flutter_pdfview/pull/95) @krispypen
- Close [#94](https://github.com/endigo/flutter_pdfview/issues/94) @macitkaraca

## 1.0.3+2

- Add default proguard-rules.
- Closes [#87](https://github.com/endigo/flutter_pdfview/issues/87)

## 1.0.3+1

- Format lib/flutter_pdfview.dart

## 1.0.3

- [#81](https://github.com/endigo/flutter_pdfview/pull/81) add support for handle url navigation on flutter.

## 1.0.2+4

- [#78](https://github.com/endigo/flutter_pdfview/pull/78) fix unlimited zoom out in iOS. @daanporon

## 1.0.2+3

- Close [#72](https://github.com/endigo/flutter_pdfview/issues/72)
- Fix internal page links

## 1.0.2+2

- Close [#20](https://github.com/endigo/flutter_pdfview/issues/20)
- Add support tap on link inside the pdf

## 1.0.2+1

- Close [#67](https://github.com/endigo/flutter_pdfview/issues/67)

## 1.0.2

- pod_target_xcconfig suggested by @zhenpeng0hou

## 1.0.1

- Add support on FitPolicy on android

## 1.0.0+12

- FIX: plugin class name

## 1.0.0+11

- add defaultPage option

## 1.0.0+10

- [#36](https://github.com/endigo/flutter_pdfview/pull/36) support onError handlers
- update example with onError handler

## 1.0.0+9

- Avoid Android Native crash when file is not valid

## 1.0.0+8

- FIX: [#21](https://github.com/endigo/flutter_pdfview/issues/21)

## 1.0.0+7

- upgrade path_provider version

## 1.0.0+6

- FIX: onRender not works in iOS

## 1.0.0+5

- onRender handlers added
- onError, onPageError handlers added (Android only)
- Add example snippet in readme

## 1.0.0+4

- Add controller functions description in document

## 1.0.0+3

- Support `enableSwipe` in iOS

## 1.0.0+2

- Set correct scale in iOS

## 1.0.0+1

- Update pub description

## 1.0.0

- Initial Release
- Works better
