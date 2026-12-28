# flutter_pdfview

PDF viewer for Flutter on iOS, Android, web, macOS, Windows and Linux. On mobile it
shows documents with the platform's own renderer, so there is no PDF engine to
bundle: PDFKit on iOS, and Jetpack `androidx.pdf` on Android. On the web and desktop
it draws them with a [renderer written in Rust](#web-and-desktop), which apps can also
choose [on Android](#android-engines) and [on iOS](#ios-engines).

**[Documentation](https://endigo.github.io/flutter_pdfview/)** · **[Quick start](https://endigo.github.io/flutter_pdfview/start/quick-start/)** ·
**[Live demo](https://endigo.github.io/flutter_pdfview/demo/)** · [Compared with other packages](https://endigo.github.io/flutter_pdfview/start/comparison/) ·
[Roadmap](https://endigo.github.io/flutter_pdfview/project/roadmap/)

<p align="center">
<a  href="https://www.buymeacoffee.com/endigo" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/lato-blue.png" alt="Buy Me A Coffee" height=60 ></a>
</p>

- **Open from anywhere:** assets, files, `content://` URIs, bytes and URLs ([Loading documents](#loading-documents))
- **Offline:** downloads can stay on the device, and are checked for changes ([Caching](#download-progress-and-caching))
- **Text layer:** search with highlights, text selection, and control over copying ([Text layer](#text-layer))
- **Password-protected PDFs,** with a callback to prompt the user and retry ([Passwords](#password-protected-documents))
- **Every script:** Chinese, Hindi, Thai and other text shows, also with fonts that you supply ([Fonts](#fonts-for-other-scripts))
- **Dark mode** that follows your app's theme, without turning photos into negatives, and sepia pages
- **Two pages side by side** on tablets and wide windows, and right-to-left reading ([Page layout](#page-layout))
- **Table of contents** read from the document ([Contents](#contents-outline))
- **Pages as images,** without a viewer, for thumbnails and covers ([Pages as images](#pages-as-images))
- **Paging, zoom, fit and alignment** controls, driven from Dart through `PDFViewController`

## Documentation

The [documentation site](https://endigo.github.io/flutter_pdfview/) has search and a page for every topic:

| Section | Pages |
|:--------|:------|
| **Start** | [Installation](https://endigo.github.io/flutter_pdfview/start/installation/) · [Quick start](https://endigo.github.io/flutter_pdfview/start/quick-start/) · [Migrating from 1.x](https://endigo.github.io/flutter_pdfview/start/migrating/) · [Compared with other packages](https://endigo.github.io/flutter_pdfview/start/comparison/) |
| **Guides** | [Loading documents](https://endigo.github.io/flutter_pdfview/guides/loading-documents/) · [Downloads and caching](https://endigo.github.io/flutter_pdfview/guides/downloads/) · [Navigation and zoom](https://endigo.github.io/flutter_pdfview/guides/navigation/) · [Page layout](https://endigo.github.io/flutter_pdfview/guides/page-layout/) · [Reader controls](https://endigo.github.io/flutter_pdfview/guides/reader-controls/) · [Text layer](https://endigo.github.io/flutter_pdfview/guides/text-layer/) · [Text of a page](https://endigo.github.io/flutter_pdfview/guides/page-text/) · [Highlights](https://endigo.github.io/flutter_pdfview/guides/annotations/) · [Widgets on pages](https://endigo.github.io/flutter_pdfview/guides/page-widgets/) · [Passwords](https://endigo.github.io/flutter_pdfview/guides/passwords/) · [Pages as images](https://endigo.github.io/flutter_pdfview/guides/pages-as-images/) · [Fonts](https://endigo.github.io/flutter_pdfview/guides/fonts/) |
| **Platforms** | [Android](https://endigo.github.io/flutter_pdfview/platforms/android/) · [iOS](https://endigo.github.io/flutter_pdfview/platforms/ios/) · [Web and desktop](https://endigo.github.io/flutter_pdfview/platforms/web-desktop/) |
| **Reference** | [Options](https://endigo.github.io/flutter_pdfview/reference/options/) · [Controller](https://endigo.github.io/flutter_pdfview/reference/controller/) · [Troubleshooting](https://endigo.github.io/flutter_pdfview/help/troubleshooting/) · [Limitations](https://endigo.github.io/flutter_pdfview/help/limitations/) |

## Screenshots

### Reader examples

The [example app](example/) includes a picture book with timed page turns,
a reader with thumbnail previews and bookmarks, a two-page reader for tablets
and foldables, a book with a page flip animation, and an Arabic edition with
right-to-left swipes. Tap the code icon in each reader to see how it works.

<table>
<tr><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/story.png" width="200" alt="Picture book with playback controls"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/controls.png" width="200" alt="Reader with a page slider and a saved bookmark"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/rtl.png" width="200" alt="Arabic story with mirrored controls"></td></tr>
<tr><td align="center">Animated reader</td><td align="center">Custom controls</td><td align="center">RTL reader</td></tr>
</table>

### iOS (PDFKit)

<table>
<tr><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/home.png" width="200" alt="iOS: Showcase"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/reader.png" width="200" alt="iOS: Reader"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/search.png" width="200" alt="iOS: Find in document"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/reader-dark.png" width="200" alt="iOS: Dark pages"></td></tr>
<tr><td align="center">Showcase</td><td align="center">Reader</td><td align="center">Find in document</td><td align="center">Dark pages</td></tr>
</table>

### Android (androidx.pdf)

<table>
<tr><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/android/home.png" width="200" alt="Android: Showcase"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/android/reader.png" width="200" alt="Android: Reader"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/android/search.png" width="200" alt="Android: Find in document"></td><td><img src="https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/android/reader-dark.png" width="200" alt="Android: Dark pages"></td></tr>
<tr><td align="center">Showcase</td><td align="center">Reader</td><td align="center">Find in document</td><td align="center">Dark pages</td></tr>
</table>

From the [example app](example/). Run it with `flutter run` in `example/` to try every
feature; its **Playground** screen shows the `PDFView(...)` code for whatever options you set.

## Contents

- [Screenshots](#screenshots)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Loading documents](#loading-documents) · [Download progress and caching](#download-progress-and-caching)
- [Reader controls and saved pages](#reader-controls-and-saved-pages) · [Viewer capabilities](#viewer-capabilities)
- [Navigating and zooming](#navigating-and-zooming) · [Page layout](#page-layout) · [Contents](#contents-outline)
- [Android engines](#android-engines) · [iOS engines](#ios-engines) · [Web and desktop](#web-and-desktop)
- [All options](#all-options) · [Controller methods](#controller-methods)
- [Password-protected documents](#password-protected-documents) · [Text layer](#text-layer) · [Text of a page](#text-of-a-page) · [Widgets on pages](#widgets-on-pages) · [Highlights and markers](#highlights-and-markers) · [Pages as images](#pages-as-images) · [Fonts for other scripts](#fonts-for-other-scripts)
- [Migrating from 1.x](#migrating-from-1x)
- [Troubleshooting](#troubleshooting)
- [Limitations](#limitations)

## Installation

```yaml
dependencies:
  flutter_pdfview: ^2.9.0
  material_ui: ^1.0.0 # if your app imports package:material_ui/material_ui.dart
```

Requires **Flutter >= 3.44.0** and **Dart >= 3.12.0**. Upgrading from 1.x? See
[Migrating from 1.x](#migrating-from-1x) for what changes.

### Platform setup

**Android.** The default engine needs Android 9 (API 28), Android Gradle Plugin
8.9.1 or later, and an app that compiles against SDK 36 and SDK extension 19.
Set these in `android/app/build.gradle`:

```groovy
android {
    compileSdk 36
    compileSdkExtension 19   // required by androidx.pdf
    defaultConfig {
        minSdkVersion 28
    }
}
```

To open `PdfSource.network` documents, the app needs the internet permission. Flutter's
template has it only for debug and profile builds, so downloads fail in the released app until
you add it to `android/app/src/main/AndroidManifest.xml`, inside `<manifest>`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
```

Need an older Android version or horizontal paging? Add another engine instead of
raising the minimum: see [Android engines](#android-engines).

**iOS.** iOS 13 or later. With CocoaPods, make sure `ios/Podfile` has
`platform :ios, '13.0'` (or higher). Swift Package Manager is supported too.

**macOS.** To open `PdfSource.network` documents, the app's sandbox must allow
outgoing connections. Add this to `macos/Runner/DebugProfile.entitlements` and
`macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.network.client</key>
<true/>
```

**Web, Windows and Linux.** Nothing to set up. See
[Web and desktop](#web-and-desktop) for supported systems.

On mobile, no permissions are needed to open files your app owns, its assets, or documents
the user picks with the system file picker.

## Quick start

```dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

class ManualScreen extends StatelessWidget {
  const ManualScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Manual')),
      body: PDFView(
        source: const PdfSource.asset('assets/manual.pdf'),
        onError: (error) => debugPrint('PDF error: $error'),
      ),
    );
  }
}
```

List the file under `flutter: assets:` in your app's `pubspec.yaml`, as with any
asset.

## Loading documents

*On the docs site: [Loading documents](https://endigo.github.io/flutter_pdfview/guides/loading-documents/)*

Pass a `PdfSource` as `source`:

| Source | Use it for | How it loads |
|:-------|:-----------|:-------------|
| `PdfSource.asset('assets/a.pdf')` | PDFs shipped with the app | Natively from the app bundle; the bytes never pass through Dart |
| `PdfSource.file(path)` | Files your app downloaded or saved (not on the web) | Natively from disk |
| `PdfSource.uri(uri)` | `file:` URIs, `content:` URIs on Android (file pickers, other apps), and `blob:` URLs on the web ([file inputs](#files-the-user-picks-in-a-browser)) | Natively; on the web, read into memory |
| `PdfSource.network(url, headers: ...)` | Documents on a server | Downloaded to a temporary file (to memory on the web), then opened |
| `PdfSource.bytes(data)` | Documents you already hold in memory, such as a file picked in a browser | Copied to the renderer |

```dart
// A URL, with an auth header and a spinner while it downloads.
PDFView(
  source: PdfSource.network(
    Uri.parse('https://example.com/statement.pdf'),
    headers: {'Authorization': 'Bearer $token'},
  ),
  placeholder: const Center(child: CircularProgressIndicator()),
  onError: (error) => showError(error), // network errors and non-2xx statuses too
)

// A document the user picked (a content:// URI on Android).
PDFView(source: PdfSource.uri(pickedUri))
```

### Files the user picks in a browser

A browser does not tell your app where a file is, so `PdfSource.file` cannot open it.
Give `PdfSource.uri` an object URL for the file from an `<input type="file">` instead,
using [`package:web`](https://pub.dev/packages/web):

```dart
import 'dart:js_interop';
import 'package:web/web.dart' as web;

// Call this when the user taps a button.
void pickPdf() {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'application/pdf';
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file == null) return;
    final url = web.URL.createObjectURL(file);
    setState(() => _source = PdfSource.uri(Uri.parse(url)));
  }).toJS;
  input.click();
}
```

Call `web.URL.revokeObjectURL` with the URL once you no longer show the document. If a
file picker package gives you the bytes, pass them to `PdfSource.bytes`.

Tips:

- **On mobile, prefer asset, file and URI sources over bytes.** `PdfSource.bytes` copies the
  whole document across the platform channel, and Android then writes it to a file
  anyway, because the renderer needs one.
- **Changing `source` loads the new document** in the same `PDFView`. Sources
  compare by value, so rebuilding with an equal source keeps the document open.
- **Network caching is opt-in.** It can last while the app runs, or keep documents after a restart:
  see [Download progress and caching](#download-progress-and-caching).
- **Plain `http://` URLs are blocked by default** on Android 9+ and iOS. Use
  `https://`.
- **On the web, the server must allow your site to read the file** (CORS), including any
  custom `headers`.
- **`filePath` and `pdfData` still work**: they are the same as
  `PdfSource.file` and `PdfSource.bytes`.
- PDF is the only document format.

### Download progress and caching

*On the docs site: [Downloads and caching](https://endigo.github.io/flutter_pdfview/guides/downloads/)*

Create a cache once outside `build` and share it between views for the same
user. Leave out `cache` to release each download when its viewer closes.

```dart
final cache = PdfDownloadCache(maxEntries: 4, duration: const Duration(minutes: 15));

PDFView(
  source: PdfSource.network(url, cache: cache),
  onDownloadProgress: (received, total) => debugPrint('$received of ${total ?? "?"} bytes'),
  loadingBuilder: (context, progress) =>
      Center(child: CircularProgressIndicator(value: progress)),
  errorBuilder: (context, error, retry) =>
      Center(child: TextButton(onPressed: retry, child: const Text('Retry'))),
)
```

`loadingBuilder` takes precedence over `placeholder`. Progress is between 0
and 1, or null when the total is unknown. On the web the total is also unknown
when the browser cannot show whether a cross-origin response was compressed.
A cache hit sends no download events.
On a download failure, `onError` still fires. A retry starts a fresh request.
These builders cover the network transfer only. After the file opens, use
`onRender`, `onError` and `onPasswordRequired` as usual.

The session cache holds temporary files (blob URLs on the web) and evicts the
least recently used document first. The key includes the URL and explicit
request headers. Use a separate cache per account and call `cache.clear()` on
sign-out, especially when authentication uses browser cookies. Clearing leaves
open viewers readable. Responses with `no-store` or `no-cache` are skipped
and a shorter `max-age` limits retention. The cache does not revalidate files.

With the Rust engine, a large document can show its first pages while it is still downloading, if the
server supports range requests:

```dart
PDFView(source: PdfSource.network(url, progressive: true))
```

See [Show pages while the document downloads](https://endigo.github.io/flutter_pdfview/guides/downloads/#show-pages-while-the-document-downloads).

To open documents again after a restart, or offline, save them on the device:

```dart
PDFView(source: PdfSource.network(url, cache: PdfDownloadCache.persistent()))
```

A saved document opens without a request for up to 7 days. After that the server is asked whether it
changed; if it cannot be reached, the saved document opens. Give each signed-in user a `name` of
their own, and a document whose URL or token changes a `cacheKey`. See
[Keep documents after an app restart](https://endigo.github.io/flutter_pdfview/guides/downloads/#keep-documents-after-an-app-restart).

## Navigating and zooming

*On the docs site: [Navigation and zoom](https://endigo.github.io/flutter_pdfview/guides/navigation/)*

`onViewCreated` hands you a `PDFViewController`. It, together with
`onPageChanged`, is all you need for your own page slider, "go to page" field or
zoom buttons:

```dart
PDFViewController? _controller;
int _page = 0, _pages = 0;

PDFView(
  source: source,
  onViewCreated: (controller) => _controller = controller,
  onRender: (pages) => setState(() => _pages = pages ?? 0),
  onPageChanged: (page, total) => setState(() => _page = page ?? 0),
)

// A page slider:
Slider(
  value: _page.toDouble(),
  max: _pages > 1 ? (_pages - 1).toDouble() : 1,
  onChanged: (value) => _controller?.setPage(value.round()),
)

// Zoom in by 50%:
final scale = await _controller!.getScale();
await _controller!.setScale(scale * 1.5);
```

`minZoom` and `maxZoom` are relative to the fitted page on every platform: `1.0` is
fitted per `fitPolicy`. So are `getScale` and `setScale`, except with PDFKit on
iOS. There they use PDFKit's own scale, where `1.0` is one logical pixel per PDF point and a fitted
page has another value. Multiplying what `getScale` returns works everywhere.
`setScale` stays within the zoom limits, except on the PDFium engine.

### Reader controls and saved pages

*On the docs site: [Reader controls](https://endigo.github.io/flutter_pdfview/guides/reader-controls/)*

Use `PdfPageScrubber` inside a Material surface to preview a page number while
dragging and jump once on release. `PdfZoomPresets` offers percentages of a
reference scale. A fitted page has scale 1, except with PDFKit on iOS, where
rotating or resizing the view changes it. `getFitScale()` tells it at the moment it is
asked, so multiply by it when a preset is chosen.

```dart
PdfPageScrubber(
  page: _page,
  pageCount: _pages,
  onPageSelected: (page) => _controller?.setPage(page),
)

PdfZoomPresets(
  factors: const [1.0, 1.5, 2.0],
  onSelected: (factor) async =>
      _controller?.setScale(factor * await _controller!.getFitScale()),
)
```

`PdfReadingState` holds the last page, personal bookmarks and display choices.
Use one record per user and document in your own store. Restore it before
building the viewer. Page indexes start at zero and `progress(pageCount)`
includes the current page, so the last page reports 1.

```dart
// Restore from a JSON-compatible map. Use PdfReadingState() for a new book.
var reading = PdfReadingState.fromMap(saved);
final display = reading.preferences;

PDFView(
  source: source,
  defaultPage: reading.page,
  colorMode: display.colorMode,
  pageMode: display.pageMode,
  fitPolicy: display.fitPolicy,
  swipeHorizontal: display.horizontal,
  rtl: display.rtl,
  onPageChanged: (page, total) {
    if (page == null) return;
    reading = reading.copyWith(page: page);
    save(reading.toMap());
  },
)

// In a bookmark button handler
reading = reading.toggleBookmark();
save(reading.toMap());
```

The [example reader](example/lib/src/reader_screen.dart) uses all three APIs.
Its [home screen](example/lib/src/home_screen.dart) saves the bundled books
with `shared_preferences`. The plugin has no dependency on that store.

### Viewer capabilities

In `onViewCreated`, call `final caps = await controller.getCapabilities();`.
Use `supportsSearch`, `supportsSelection`, `supportsOutline`,
`supportsHorizontalPaging`, `supportsDoublePage` and `supportsRtl` to decide
which controls to offer. These flags describe the engine on this device.
A document can still have no outline or searchable text.

## Page layout

*On the docs site: [Page layout](https://endigo.github.io/flutter_pdfview/guides/page-layout/)*

Pages scroll vertically, one below the other, unless you ask for something else:

```dart
PDFView(
  source: source,
  // Two pages side by side while the view is at least 600 logical pixels wide.
  pageMode: PdfPageMode.auto,
  // Turn pages sideways. Not on Android's default engine.
  swipeHorizontal: true,
  // Fit the whole page, or pair of pages, into the view.
  fitPolicy: FitPolicy.BOTH,
)
```

- **One page per screen:** `swipeHorizontal: true` with `fitPolicy: FitPolicy.BOTH` shows
  one whole page and turns to the next with a swipe. `pageFling` and `pageSnap` keep it from
  stopping between two pages.
- **Two pages:** `PdfPageMode.double` always shows two, `PdfPageMode.auto` only where there
  is room, following rotation, folding and window size. Pages are paired from the start
  of the document: 1 and 2, 3 and 4. `fitPolicy` fits the pair.
- **The current page of a pair** is its first page after a swipe or scroll. After `setPage`
  or a search match it is the page you went to, until the reader moves to another pair.
- **Right to left:** with `rtl: true` and `swipeHorizontal`, page 1 is at the right
  and the next page comes in from the left. In a pair, the earlier page is on the right.
  Page indexes stay the same. The option does not follow `Directionality`.
- **No sliding:** `animatePageChanges: false` shows the next page at once when the reader
  swipes sideways. `setPage` has its own `withAnimation`.

All of these except `fitPolicy` and `swipeHorizontal` can change while the document is open.
[All options](#all-options) lists what each engine supports.

## Contents (outline)

*On the docs site: [Contents](https://endigo.github.io/flutter_pdfview/guides/outline/)*

`getOutline()` returns the bookmarks of the document as a tree:

```dart
Future<void> printContents(PDFViewController controller) async {
  if (!await controller.isOutlineSupported()) return;
  for (final PdfOutlineEntry entry in await controller.getOutline()) {
    debugPrint('${entry.title}: page ${entry.pageIndex}, ${entry.children.length} below it');
  }
}

Future<void> goTo(PDFViewController controller, PdfOutlineEntry entry) async {
  final int? page = entry.pageIndex;
  if (page != null) await controller.setPage(page);
}
```

Call it after `onRender`. An empty list means that the document has no outline. On Android's
default engine, which cannot read outlines, `isOutlineSupported()` is `false` and
`getOutline()` throws `UnsupportedError`.

`pageIndex` is null for a heading that only groups its `children`, and for a web link, which has
a `uri`. `target` is the place on the page, if the document names one, in the same
coordinates as [`onPageTap`](#detecting-taps-ontap). The PDFium engine gives neither `uri` nor
`target`. A very large outline is cut short, after 10,000 entries with PDFium and 100,000 with
the Rust engine. The example app's
[`contents_panel.dart`](example/lib/src/contents_panel.dart) shows the tree in a sheet.

## Android engines

*On the docs site: [Android](https://endigo.github.io/flutter_pdfview/platforms/android/)*

Since 2.0, Android renders PDFs with **Android's own PDF engine** through
Jetpack [`androidx.pdf`](https://developer.android.com/jetpack/androidx/releases/pdf),
so your app no longer ships PDFium. It also brings the
[text layer](#text-layer) — search, selection and copy control — to Android.

It needs Android 9 (API 28) and `compileSdkExtension 19`; see
[Platform setup](#platform-setup).

Two other engines are opt-in. Choose the Rust engine if your app needs **horizontal paging**
(`swipeHorizontal`, `pageFling`, `pageSnap`) or must run on **Android 7 or 8**:

- **`flutter_pdfview_android_rust`**: the same engine and viewer as on the
  [web and desktop](#web-and-desktop). It has the text layer on every Android version it
  supports, so your app behaves the same everywhere.
- **`flutter_pdfview_android_pdfium`**: the engine `flutter_pdfview` 1.x used.
  [Deprecated](#moving-from-the-pdfium-package), and only needed for Android 5 and 6.

Add **one** of them next to `flutter_pdfview`:

```yaml
dependencies:
  flutter_pdfview: ^2.7.0
  flutter_pdfview_android_rust: ^0.1.3
```

Nothing else changes in your code, and other platforms are unaffected.

| | Default (`androidx.pdf`) | `flutter_pdfview_android_rust` | `flutter_pdfview_android_pdfium` |
|---|---|---|---|
| Minimum Android | 9 (API 28) | 7.0 (API 24) | 5.0 (API 21) |
| Bundled native PDF libraries | None | 4–7 MB per CPU architecture | PDFium, several MB per CPU architecture |
| Text layer (search, selection, copy control) | ✅ on Android 15+, or Android 11+ with the PDF system update; ❌ on Android 9–10 | ✅ | ❌ (`UnsupportedError`) |
| [Text of a page](#text-of-a-page) (`pageText`) | ✅ on Android 15+, or Android 11+ with the PDF system update | ✅ | ❌ |
| [Widgets on pages](#widgets-on-pages) | ❌ | ✅ | ❌ |
| Password-protected PDFs | ✅ on Android 15+, or Android 11+ with the PDF system update; on Android 9–10 `onError` explains why it cannot open them | ✅ | ✅ |
| Horizontal paging (`swipeHorizontal`, `pageFling`, `pageSnap`) | ❌ vertical only | ✅ | ✅ |
| Two pages side by side (`pageMode`) | ✅ | ✅ | ❌ |
| Right to left (`rtl`) | ❌ | ✅ | ❌ |
| Contents (`getOutline`) | ❌ (`UnsupportedError`) | ✅ | ✅ without `target` and `uri` |
| `thumbnailRatio`, `useBestQuality`, `enableAntialiasing`, `enableRenderDuringScale` | Ignored (managed by Android) | Ignored | ✅ |
| `setPage(withAnimation:)` | Ignored | ✅ | ✅ |
| Drawn as | Platform view | Flutter widget | Platform view |

### Speed, memory and size

Lower is better, and the best of each row is bold:

| | Default (`androidx.pdf`) | `flutter_pdfview_android_rust` | `flutter_pdfview_android_pdfium` |
|---|---|---|---|
| Open a 36-page guide | 316 ms | **67 ms** | 114 ms |
| Open 1000 pages of text | 1049 ms | **81 ms** | 147 ms |
| Open a scan (300 dpi) | 586 ms | **165 ms** | 233 ms |
| Open detailed vector drawings | 1550 ms | **267 ms** | 966 ms |
| Jump to a page, 1000 pages of text | 64 ms | **55 ms** | 79 ms |
| Jump to a page, scan | 416 ms | **155 ms** | 190 ms |
| Zoom in, 1000 pages of text | 150 ms | **48 ms** | 62 ms |
| Zoom in, scan | 584 ms | **47 ms** | 98 ms |
| Memory, 1000 pages of text | 233 MB | **200 MB** | 244 MB |
| Memory, scan | **252 MB** | 263 MB | 506 MB |
| Example app for arm64 | **17.4 MB** | 22.4 MB | 29.0 MB |

Measured with 2.6.0 in release mode on one phone, a Redmi Note 10 with Android 12: the median of
three runs, from the request until the page is sharp on screen. Memory is that of the whole app.
The default engine uses the PDF renderer of the phone's Android version, so it can be faster or
slower on other phones. All three scrolled smoothly, with 2–6% of the frames late.

### Moving from the PDFium package

`flutter_pdfview_android_pdfium` is **deprecated** since 2.9. It keeps working with `flutter_pdfview` 2.x,
but gets no new features. In our [measurements](#speed-memory-and-size) the Rust engine is faster and needs less
memory, and it has a text layer, two pages side by side and right-to-left reading.

```yaml
dependencies:
  # flutter_pdfview_android_pdfium: ^1.2.0  # remove
  flutter_pdfview_android_rust: ^0.1.3
```

Your Dart code stays the same. What differs:

- It needs Android 7.0 (API 24). Apps for Android 5 and 6 can stay on the PDFium package.
- `thumbnailRatio`, `useBestQuality`, `enableAntialiasing` and `enableRenderDuringScale` have no effect.
- `setScale` stays within `minZoom` and `maxZoom`.
- If you added JitPack to your Gradle files only for the PDFium package, you can remove it.

## iOS engines

*On the docs site: [iOS](https://endigo.github.io/flutter_pdfview/platforms/ios/)*

PDFKit, which is part of iOS, draws the pages unless your app chooses the engine and viewer of the
[web and desktop](#web-and-desktop) instead. Add its package next to `flutter_pdfview`:

```yaml
dependencies:
  flutter_pdfview: ^2.10.0
  flutter_pdfview_ios_rust: ^0.1.0
```

Nothing else changes in your code, unless it relies on PDFKit's zoom values. Other platforms are
unaffected.

| | Default (PDFKit) | `flutter_pdfview_ios_rust` |
|---|---|---|
| Minimum iOS | 13 | 13 |
| Drawn as | Platform view | Flutter widget, so `ColorFiltered`, `ShaderMask` and `Opacity` apply to the pages |
| [Widgets on pages](#widgets-on-pages) | ❌ | ✅ |
| `getScale` and `setScale` | `1.0` is one logical pixel per PDF point | `1.0` is the fitted page, as on every other platform |
| `setPage(withAnimation:)` | Ignored | ✅ |
| Right-to-left pairs of pages with different sizes | Drawn in the wrong places in some modes | ✅ |
| Form fields without an appearance | Usually drawn | Drawn, except signatures |

### Speed, memory and size on iOS

Lower is better, and the better of each row is bold:

| | Default (PDFKit) | `flutter_pdfview_ios_rust` |
|---|---|---|
| Open a 36-page guide | 354 ms | **75 ms** |
| Open 1000 pages of text | 395 ms | **75 ms** |
| Open a scan (300 dpi) | 395 ms | **107 ms** |
| Open detailed vector drawings | 611 ms | **158 ms** |
| Jump to a page, 1000 pages of text | **50 ms** | 65 ms |
| Jump to a page, scan | 160 ms | **100 ms** |
| Jump to a page, detailed vector drawings | 365 ms | **133 ms** |
| Zoom in, 1000 pages of text | **49 ms** | 66 ms |
| Zoom in, scan | 148 ms | **103 ms** |
| Zoom in, detailed vector drawings | **100 ms** | 112 ms |
| Memory, 1000 pages of text | 230 MB | **165 MB** |
| Memory, scan | 258 MB | **197 MB** |
| Added to the app | **Nothing** | 6 MB, 3 MB compressed |

Measured in release mode on one phone, an iPhone 15 Pro with a beta of iOS 27.4, just before 2.7.0:
the median of three rounds, from the request until the page stops changing on screen. The times come
from recorded frames, so differences of less than about 17 ms mean little. Memory is that of the whole
app.

## Web and desktop

*On the docs site: [Web and desktop](https://endigo.github.io/flutter_pdfview/platforms/web-desktop/)*

On the web, macOS, Windows and Linux, `flutter_pdfview` uses
[`flutter_pdfview_rust`](https://pub.dev/packages/flutter_pdfview_rust), which it
already depends on. Pages are drawn by [hayro](https://github.com/LaurenzV/hayro), a
PDF renderer written in Rust, off the UI thread. You do not need Rust to build your
app. Mobile apps do not contain the renderer, unless they opt in on
[Android](#android-engines) or [iOS](#ios-engines).

| | Supported systems |
|---|---|
| macOS | Apple silicon and Intel |
| Windows | x64 and Arm64 |
| Linux | x64 and arm64, glibc 2.35 or later |
| Web | Browsers that Flutter supports |

The renderer adds about 6 MB per architecture to a macOS app. On the web it is about 6 MB
(2.5 MB with gzip), fetched when the first document opens.

The viewer has what desktop users expect: wheel and trackpad scrolling, zoom with
Ctrl or Cmd and the wheel, text selection with the mouse, a right-click menu, and
keyboard shortcuts for paging, zoom, select all and copy. Shortcuts work once the user has
clicked in the document. On touch screens a long press selects a word and shows handles
and a menu.

It is an ordinary Flutter widget, not a platform view, so `ColorFiltered`, clipping and
other effects apply to it. The
[package's README](https://pub.dev/packages/flutter_pdfview_rust) covers building the
renderer yourself, Content-Security-Policy and known limitations.

## All options

*On the docs site: [Options](https://endigo.github.io/flutter_pdfview/reference/options/)*

With `flutter_pdfview_android_rust`, Android matches the *Web and desktop* column. With
`flutter_pdfview_ios_rust`, so does iOS.

| Name | Android (default) | Android ([PDFium](#android-engines)) | iOS | [Web and desktop](#web-and-desktop) | Default |
|:-----|:-----:|:-----:|:-----:|:-----:|:-----:|
| defaultPage | ✅ | ✅ | ✅ | ✅ | `0` |
| onViewCreated | ✅ | ✅ | ✅ | ✅ | `null` |
| onRender | ✅ | ✅ | ✅ | ✅ | `null` |
| onPageChanged | ✅ | ✅ | ✅ | ✅ | `null` |
| onLoadComplete | ✅ | ✅ | ✅ | ✅ | `null` |
| onDraw | ✅ | ✅ | ✅ | ✅ | `null` |
| onTap | ✅ | ✅ | ✅ | ✅ | `null` |
| onPageTap | ✅ | ✅ | ✅ | ✅ | `null` |
| annotations | ✅ | ✅ | ✅ | ✅ | none |
| onAnnotationTap | ✅ | ✅ | ✅ | ✅ | `null` |
| onTextSelectionChanged | ✅¹ | ❌ | ✅ | ✅ | `null` |
| onSearchResultChanged | ✅¹ | ❌ | ✅ | ✅ | `null` |
| enableTextSelection | ✅¹ | ❌ | ✅ | ✅ | `true` |
| enableCopy | ✅¹ | ❌ | ✅ | ✅ | `true` |
| selectionActions | ✅¹ | ❌ | ✅ | ✅ | none |
| pageWidgetsBuilder | ❌ | ❌ | ❌ | ✅ | `null` |
| onError | ✅ | ✅ | ✅ | ✅ | `null` |
| onPageError | ✅ | ✅ | ❌ | ✅ | `null` |
| onPasswordRequired | ✅¹ | ✅ | ✅ | ✅ | `null` |
| onLinkHandler | ✅ | ✅ | ✅ | ✅ | `null` |
| gestureRecognizers | ✅ | ✅ | ✅ | ✅ | `null` |
| source | ✅ | ✅ | ✅ | ✅ |  |
| filePath / pdfData | ✅ | ✅ | ✅ | ✅ |  |
| onDownloadProgress | ✅ | ✅ | ✅ | ✅ | `null` |
| loadingBuilder | ✅ | ✅ | ✅ | ✅ | `null` |
| errorBuilder | ✅ | ✅ | ✅ | ✅ | `null` |
| placeholder | ✅ | ✅ | ✅ | ✅ | empty box |
| fitPolicy | ✅ | ✅ | ✅ | ✅ | `FitPolicy.WIDTH` |
| pageAlignment* | ✅ | ✅ | ✅ | ✅ | `PageAlignment.center` |
| enableSwipe | ✅ | ✅ | ✅ | ✅ | `true` |
| enableDoubleTap | ✅ | ✅ | ✅ | ✅ | `true` |
| swipeHorizontal | ❌ | ✅ | ✅ | ✅ | `false` |
| pageMode | ✅ | ❌ | ✅ | ✅ | `PdfPageMode.single` |
| rtl | ❌ | ❌ | ✅ | ✅ | `false` |
| animatePageChanges | ❌ | ✅ | ✅ | ✅ | `true` |
| password | ✅¹ | ✅ | ✅ | ✅ | `null` |
| colorMode | ✅ | ✅ | ✅ | ✅ | `PdfColorMode.system` |
| autoSpacing* | ✅ | ✅ | ✅ | ✅ | `true` |
| spacing* | ✅ | ✅ | ✅ | ✅ | `null` |
| pageFling | ❌ | ✅ | ✅ | ✅ | `true` |
| pageSnap | ❌ | ✅ | ❌ | ✅ | `true` |
| preventLinkNavigation | ✅ | ✅ | ✅ | ✅ | `false` |
| backgroundColor | ✅ | ✅ | ✅ | ✅ | `null` |
| minZoom | ✅ | ✅ | ✅ | ✅ | 1.0 |
| maxZoom | ✅ | ✅ | ✅ | ✅ | 4.0 |
| showScrollIndicators* | ✅ | ✅ | ✅ | ✅ | `false` |
| enableAntialiasing | ❌ | ✅ | ❌ | ❌ | `true` |
| useBestQuality | ❌ | ✅ | ❌ | ❌ | `true` |
| enableRenderDuringScale | ❌ | ✅ | ❌ | ❌ | `true` |
| thumbnailRatio* | ❌ | ✅ | ❌ | ❌ | 0.8 |

¹ Needs Android 15, or Android 11+ with the PDF system update (S extension 13). On older devices text queries throw `UnsupportedError` and a password-protected file reports `onError` instead; check `isTextLayerSupported()`.

Notes:
- Give exactly one of `source`, `filePath` and `pdfData` — see [Loading documents](#loading-documents). `placeholder` shows while a `PdfSource.network` document downloads.
- `enableTextSelection` and `enableCopy` work everywhere except with the PDFium engine. With `flutter_pdfview_android_pdfium` there is no text layer, so they have no effect — see [Text layer](#text-layer), and always check `isTextLayerSupported()` before offering that UI.
- `pageMode`, `rtl` and `animatePageChanges` are explained in [Page layout](#page-layout). On iOS, two pages side by side and right-to-left pages always turn page by page when `swipeHorizontal` is set, also with `pageFling: false`. Before iOS 27, where PDFKit cannot slide pairs, the next pair appears at the end of the swipe, as with `animatePageChanges: false`. An engine that cannot do `pageMode` or `rtl` ignores it and says so once in the log.
- `enableDoubleTap: false` turns off zooming with a double tap. On Android's default engine it also turns off zooming by dragging after a double tap. A double click with a mouse still selects a word. With the Rust viewer, it also makes `onTap` and `onPageTap` report touches at once, instead of after 300 ms.
- `swipeHorizontal`, `pageFling` and `pageSnap` need `flutter_pdfview_android_rust` or the deprecated `flutter_pdfview_android_pdfium` on Android: the default engine scrolls vertically only. `enableAntialiasing`, `useBestQuality`, `enableRenderDuringScale` and `thumbnailRatio` are PDFium-engine settings and are ignored by every other engine. See [Android engines](#android-engines).
- `colorMode` themes page content and the gutter on every platform. Values: `PdfColorMode.light`, `PdfColorMode.dark`, `PdfColorMode.sepia` (black on warm paper), `PdfColorMode.system` (default). `system` follows the app `Theme` brightness (or platform brightness when no `Theme` is present) and is resolved in Dart before being sent to the native view. That is the `Theme` from `package:material_ui`; an app still on the deprecated `package:flutter/material.dart` has a different `Theme` type, so `system` follows the platform brightness there — pass `light` or `dark` explicitly to follow such an app's theme. Dark mode uses a luminance-preserving inversion (hue kept; photos do not become pure negatives). Live updates apply without remounting the platform view.
- `backgroundColor` can be updated at runtime together with `colorMode`. Setting it back to `null` after a non-null value leaves the previous color on screen.
- `password` can be changed after the first build: the document is reopened in place, so the platform view is not recreated. See [Password-protected documents](#password-protected-documents).
- `spacing` sets the gap between pages when `autoSpacing` is true (points on iOS, logical pixels elsewhere). `null` keeps each platform's default (Android: the default engine's own gap, or 0 / 8 with top alignment on the PDFium engine; iOS 4 top+bottom / 8 bottom-only with top alignment; web and desktop 8). Creation-time only — remount the view to change it ([#335](https://github.com/endigo/flutter_pdfview/pull/335)).
- `showScrollIndicators` is ignored on iOS while horizontal page-flipping is active (`pageFling: true` together with `swipeHorizontal: true`).
- `autoSpacing` only adds gaps between pages. It does not change initial zoom or `fitPolicy` (fixed in [#150](https://github.com/endigo/flutter_pdfview/issues/150)).
- `thumbnailRatio` must be in `(0, 1]`. Higher values look sharper while tiles load but use more memory.
- `pageAlignment` controls where a document that is **shorter than the viewport** sits. The default `PageAlignment.center` matches historical AndroidPdfViewer / PDFKit behavior. Use `PageAlignment.top` so free space is below the page (typical for single-page PDFs — [#250](https://github.com/endigo/flutter_pdfview/issues/250), [#272](https://github.com/endigo/flutter_pdfview/issues/272)):

```dart
PDFView(
  source: source,
  pageAlignment: PageAlignment.top,
  backgroundColor: Colors.grey.shade200,
)
```

## Controller methods

*On the docs site: [Controller](https://endigo.github.io/flutter_pdfview/reference/controller/)*

| Name               |                                         Description                                          |                    Parameters                    |      Return      |
|:-------------------|:--------------------------------------------------------------------------------------------:|:------------------------------------------------:|:----------------:|
| getPageCount       |                                     Get total page count                                     |                        -                         | `Future<int?>`   |
| getCurrentPage     |                                       Get current page                                       |                        -                         | `Future<int?>`   |
| setPage            |                                        Go to/Set page                                        | `int page`, `withAnimation` (optional; animates on the Rust and PDFium engines, web and desktop) | `Future<bool?>`  |
| getCurrentPageSize |                        Return the width and height of the loaded page                        |                        -                         |  `Future<Size>`  |
| getScreenshot      |               Create a PNG of the contents of the PDFView and save to fileName. Returns an empty string on the web, which has no files |                `String fileName`                 | `Future<String>` |
| getPosition        | Get the position of the top left of the PDF with respect to the origin (top left of PDFView) |                        -                         | `Future<Offset>` |
| getScale           |                             Get the PDF zoom value, for zooming                              |                        -                         | `Future<double>` |
| getFitScale        |      The zoom value of a fitted page: 1, except with PDFKit, where it changes with rotation       |                        -                         | `Future<double>` |
| setPosition        | Set the position of the top left of the PDF with respect to the origin (top left of PDFView) |                `Offset position`                 |  `Future<bool>`  |
| setScale           |                             Set the PDF zoom value, for zooming                              |                  `double scale`                  |  `Future<bool>`  |
| setZoomLimits      |                  Set the minimum, maximum and mid bounds of the zoom limits                  | `double minZoom, double midZoom, double maxZoom` |  `Future<bool>`  |
| unlock             |            Reopen the document with a password, for encrypted PDFs ([#274](https://github.com/endigo/flutter_pdfview/issues/274))            |                `String password`                 |  `Future<bool>`  |
| reload             |                            Reload the PDF document in the PDFView                            |                        -                         |  `Future<bool>`  |
| getCapabilities | Available text, outline and page layout features | - | `Future<PdfCapabilities>` |
| isOutlineSupported | Whether this platform can read the contents of a document — see [Contents](#contents-outline) | - | `Future<bool>` |
| getOutline         | The contents of the document, empty if it has none | - | `Future<List<PdfOutlineEntry>>` |
| isPagePositionSupported | Whether `viewToPage` and `pageToView` work here — see [Text of a page](#text-of-a-page) | - | `Future<bool>` |
| viewToPage | The place on a page that is shown at a point of the view, null outside the pages | `Offset offset` | `Future<PdfPagePosition?>` |
| pageToView | Where in the view a place on a page is | `PdfPagePosition position` | `Future<Offset?>` |
| isTextLayerSupported | Whether this platform can search/select text — see [Text layer](#text-layer) | - | `Future<bool>` |
| searchText         | Find every occurrence of a string; activates the first match | `String query, {bool caseSensitive}` | `Future<List<PdfTextMatch>>` |
| nextMatch          | Activate the next match, wrapping at the end | - | `Future<PdfTextMatch?>` |
| previousMatch      | Activate the previous match, wrapping at the start | - | `Future<PdfTextMatch?>` |
| setCurrentMatch    | Activate a match by index | `int index` | `Future<PdfTextMatch?>` |
| clearSearch        | Clear highlights and forget the last search | - | `Future<void>` |
| getSelectedText    | The currently selected text, or null | - | `Future<String?>` |
| getSelectedTextAreas | Where the selected text is, for a [highlight](#highlights-and-markers) | - | `Future<List<PdfTextArea>>` |
| clearSelection     | Clear the current text selection | - | `Future<void>` |

## Password-protected documents

*On the docs site: [Passwords](https://endigo.github.io/flutter_pdfview/guides/passwords/)*

Pass the password up front with `password` when you already know it. When you do
not, `onPasswordRequired` tells you that the document is encrypted — either
because no password was supplied (`PDFPasswordFailure.missing`) or because the
one you supplied did not open it (`PDFPasswordFailure.incorrect`) — so you can
prompt the user and try again ([#274](https://github.com/endigo/flutter_pdfview/issues/274)):

```dart
PDFView(
  filePath: path,
  password: _password,
  onPasswordRequired: (PDFPasswordFailure failure) async {
    final String? entered = await showPasswordDialog(
      context,
      retry: failure == PDFPasswordFailure.incorrect,
    );
    if (entered != null) {
      // Either rebuild with the new password ...
      setState(() => _password = entered);
      // ... or hand it straight to the controller:
      // await controller.unlock(entered);
    }
  },
)
```

Both routes reopen the document inside the existing platform view, so a wrong
password can be retried as often as needed without rebuilding the viewer.
`onError` still fires alongside `onPasswordRequired`, so viewers written before
this callback existed keep working.

## Text layer

*On the docs site: [Text layer](https://endigo.github.io/flutter_pdfview/guides/text-layer/)*

Text selection ([#285](https://github.com/endigo/flutter_pdfview/issues/285)),
find-in-document ([#137](https://github.com/endigo/flutter_pdfview/issues/137))
and blocking copy ([#108](https://github.com/endigo/flutter_pdfview/issues/108))
all need the document's text layer.

**Supported on iOS, web, macOS, Windows and Linux, and on Android's default engine
(`androidx.pdf`)** on Android 15+, or Android 11+ devices that have the PDF system update (SDK
extension 13). On Android 9–10 the default engine renders documents but has no
text layer, so `isTextLayerSupported()` reports it per device. The opt-in
`flutter_pdfview_android_rust` engine always has one.
The opt-in `flutter_pdfview_android_pdfium` engine has no text layer:
AndroidPdfViewer's `PdfiumCore` binds none of Pdfium's `FPDFText_*` API in Java.
On Android, a search is case-insensitive in the renderer; `caseSensitive: true`
filters those hits against the page text.

**Always branch on `isTextLayerSupported()`.** The query methods throw
`UnsupportedError` where there is no text layer, deliberately: returning an empty
list would be indistinguishable from "this document contains no matches", and
apps would ship broken search without noticing. `clearSearch` and
`clearSelection` stay no-ops everywhere, because clearing nothing is truthful.

```dart
late PDFViewController controller;

if (await controller.isTextLayerSupported()) {
  final List<PdfTextMatch> matches = await controller.searchText('invoice');
  // The first match is already highlighted and scrolled into view.
  for (final PdfTextMatch match in matches) {
    debugPrint('match ${match.matchIndex} on page ${match.pageIndex}: ${match.text}');
  }
  await controller.nextMatch();     // wraps at the end
  await controller.clearSearch();
} else {
  // Hide the search UI rather than calling and catching.
}
```

Track the active match with `onSearchResultChanged`, and the user's selection
with `onTextSelectionChanged`:

```dart
PDFView(
  filePath: path,
  onSearchResultChanged: (int index, int total) => ..., // index is -1 when cleared
  onTextSelectionChanged: (String? text) => ...,        // null when cleared
)
```

### Your own actions for selected text

Add your own actions to the menu of selected text. They come after Copy and Select all:

```dart
PDFView(
  source: source,
  selectionActions: [
    PdfSelectionAction(
      title: 'Highlight',
      onPressed: (PdfSelection selection) => addHighlights(selection.areas),
    ),
    PdfSelectionAction(
      title: 'Define',
      onPressed: (PdfSelection selection) => define(selection.text),
    ),
  ],
)
```

An action gets the selected text and [where it is](#highlights-and-markers). The actions
also show with `enableCopy: false`, so your app decides what they do with the text.

### Stopping text from leaving the document (#108)

```dart
PDFView(
  filePath: path,
  enableTextSelection: false, // no long-press selection
  enableCopy: false,          // no copy / share / look-up in the edit menu
)
```

Both update at runtime without remounting the view. `enableCopy` needs a
selection to suppress, so `enableTextSelection: false` disables copying too.
On Android's default engine, `enableCopy: false` removes Copy, Copy link and the
smart actions from the selection menu. With `flutter_pdfview_android_pdfium`
both settings have no effect. Note that neither prevents screenshots, nor a user
extracting text from a copy of the file obtained elsewhere.

## Text of a page

*On the docs site: [Text of a page](https://endigo.github.io/flutter_pdfview/guides/page-text/)*

`PdfDocument.pageText` reads the text of a page without a viewer, with the place of every character:

```dart
if (await PdfDocument.isSupported()) {
  final PdfDocument document = await PdfDocument.open(source);
  if (document.isTextSupported) {
    final PdfTextPage page = await document.pageText(0);
    final int start = page.text.indexOf('Total');
    if (start >= 0) {
      final List<Rect> rects = page.rectsOf(start, start + 5); // e.g. for a PdfHighlight
    }
  }
}
```

`page.wordAt(position)` finds the word at a place, such as the one from `onPageTap`. The controller's
`viewToPage` and `pageToView` convert between points of the view and places on a page.

This works on iOS, the web and desktop, with both Rust engine packages, and with Android's default
engine, where `pageText` needs a [text layer](#text-layer). It does not work with the PDFium engine:
check `PdfDocument.isSupported()`, `isTextSupported` and `isPagePositionSupported()` first.

## Widgets on pages

*On the docs site: [Widgets on pages](https://endigo.github.io/flutter_pdfview/guides/page-widgets/)*

Place your own Flutter widgets on a page, such as form fields. They move and zoom with it:

```dart
PDFView(
  source: source,
  pageWidgetsBuilder: (BuildContext context, int pageIndex) => [
    if (pageIndex == 0)
      PdfPageWidget(
        // In PDF points from the top left corner of the page as shown.
        rect: const Rect.fromLTWH(72, 140, 300, 56),
        child: TextField(controller: _name),
      ),
  ],
)
```

This works on the web and desktop, and on phones with `flutter_pdfview_android_rust` or
`flutter_pdfview_ios_rust`. The system's viewers on Android and iOS ignore the builder: check
`PDFView.arePageWidgetsSupported()`. Nothing is written into the PDF.

## Highlights and markers

*On the docs site: [Highlights and markers](https://endigo.github.io/flutter_pdfview/guides/annotations/)*

Your app can draw highlights and markers on top of the pages, with every engine:

```dart
PDFView(
  source: source,
  annotations: const <PdfAnnotation>[
    PdfHighlight(id: 'intro', pageIndex: 0, rects: [Rect.fromLTRB(40, 80, 240, 96)]),
    PdfMarker(id: 'question', pageIndex: 0, position: Offset(300, 88), color: Colors.red),
  ],
  // Called instead of onPageTap when the tap is on a mark.
  onAnnotationTap: (PdfAnnotation annotation) => debugPrint(annotation.id),
)
```

Places are in PDF points from the top left corner of the page as it is shown, the same as in
[`onPageTap`](#detecting-taps-ontap). To change the marks, rebuild with another list; the document
stays open. The color mode of the pages does not change the colors of the marks.

To highlight what the reader selected, ask for the areas of the selection. A selection across
pages gives one area for each page:

```dart
Future<void> highlightSelection(PDFViewController controller) async {
  final List<PdfTextArea> areas = await controller.getSelectedTextAreas();
  await controller.clearSelection();
  setState(() {
    highlights = [
      ...highlights,
      for (final PdfTextArea area in areas)
        PdfHighlight(id: newId(), pageIndex: area.pageIndex, rects: area.rects),
    ];
  });
}
```

This needs a [text layer](#text-layer); without one it throws `UnsupportedError`. To place a marker
where the reader taps, use the position from `onPageTap`.

**The marks are not saved in the PDF.** Your app keeps them: `annotation.toMap()` gives a map you can
store as JSON, and `PdfAnnotation.fromMap()` reads it back. Other PDF apps do not see them. The example
app's [`annotate_screen.dart`](example/lib/src/annotate_screen.dart) shows all of this together.

## Pages as images

*On the docs site: [Pages as images](https://endigo.github.io/flutter_pdfview/guides/pages-as-images/)*

`PdfDocument` opens a document without a `PDFView` and draws its pages into images:

```dart
import 'dart:ui' as ui;
import 'package:flutter_pdfview/flutter_pdfview.dart';

Future<ui.Image?> drawCover(PdfSource source) async {
  final PdfDocument document = await PdfDocument.open(source);
  try {
    // 600 pixels wide, as high as the page needs.
    return await document.render(0, width: 600).image;
  } finally {
    await document.close();
  }
}
```

Show the image with `RawImage`, or save it with `image.toByteData(format: ui.ImageByteFormat.png)`.
It is yours: call `dispose()` when you no longer need it. It stays valid after the document closes.

Use any [`PdfSource`](#loading-documents) supported on the target platform.
`PdfSource.network` downloads the file first. To reuse a download, pass a shared
[`PdfDownloadCache`](#download-progress-and-caching).

- **`width` and `height`** are the size of the image in pixels. With one of them, the other follows
  from the shape of the page. With both, the image is the largest that fits inside them: it is never
  stretched or padded, so one side can be smaller than you asked. With neither, one point is one pixel.
  A single dimension is rounded before scaling. With both, each side is rounded after fitting.
- **`crop`** draws only a part of the page, in points from the top left corner of the page as shown.
  `width` and `height` are then the size of that part. It may reach beyond the page, where the image
  has the color of the paper.
- **`colorMode`** is `light` unless you say otherwise. `PdfColorMode.system` follows the brightness
  of the device, not your app's theme.
- **`cancel()`** on what `render` returns stops a render you no longer need. Its `image` is null
  if cancellation or closing finishes first. Dispose any image you receive even after cancellation.

The limits are 8,192 pixels per side (`PdfDocument.maxImageSide`) and 16,777,216 pixels per image
(`PdfDocument.maxImagePixels`). Use `crop` for larger pages. Even with a crop, the full page at
the requested scale must fit within 16,777,216 pixels per side. The Rust engine accepts PDFs
up to 1 GiB, or 512 MiB on 32-bit Android and the web.

`PdfPageThumbnail` draws a page as large as it is laid out, for page previews and grids:

```dart
GridView.builder(
  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160),
  itemCount: document.pageCount,
  itemBuilder: (context, index) => PdfPageThumbnail(document: document, pageIndex: index),
)
```

The thumbnails share one open document. Disposing a thumbnail cancels any pending render.
Close the document when the grid is gone, even if `open` finishes later. `colorMode` follows
your app's theme, `placeholder` shows until the page is drawn, and `errorBuilder` gets a `retry`
callback.

An empty password counts as no password. If `open` or a render’s `image` fails, the
`error` field of the `PdfDocumentException` says why.

| `PdfDocumentError` | Meaning |
|:--|:--|
| `notFound` | The source cannot be read, or the download failed |
| `invalid` | It is not a PDF that can be read |
| `passwordMissing`, `passwordIncorrect` | Open it again with `password:` |
| `unsupported` | The engine cannot do this |
| `invalidArgument` | The document is closed, there is no such page, or the crop or size is not possible |
| `internal` | The engine failed |

`PdfDocument.isSupported()` is `false` with `flutter_pdfview_android_pdfium`. The example app's
[`pages_screen.dart`](example/lib/src/pages_screen.dart) shows every page in a grid, and opens the
reader at the page you tap.

## Fonts for other scripts

*On the docs site: [Fonts for other scripts](https://endigo.github.io/flutter_pdfview/guides/fonts/)*

Most PDFs contain their fonts. For text that comes without one, the [Rust engine](#web-and-desktop) uses the fonts of the
system. The web has none: there, Chinese, Japanese and Korean page text stays blank, and form
fields and notes show boxes for letters outside the Latin alphabet. Supply a font for the writing systems your
documents use, before you open them:

```dart
void main() {
  PdfFonts.register(
    PdfFont.asset('assets/NotoSansThai-Regular.ttf', scripts: {PdfScript.thai}),
  );
  PdfFonts.register(
    PdfFont.network(
      Uri.parse('https://example.com/fonts/NotoSansSC-Regular.otf'),
      scripts: {PdfScript.simplifiedChinese},
    ),
  );
  runApp(const MyApp());
}
```

- **Loaded when needed:** a font is read only when a document has text for it. The document shows at
  once, and is drawn again when the font is there.
- **Never in the way:** if a font is missing, damaged or slow, the document shows as it would without it,
  and the debug log says why.
- **Which file:** the Regular `.ttf` or `.otf`, such as the free [Noto fonts](https://github.com/notofonts), not a
  variable font or WOFF2.

The default engines of Android and iOS always use the fonts of the system, and ignore yours.

## Detecting taps (`onTap`)

For a reliable single-tap callback, use the first-class `onTap` parameter. It
is delivered by the PDF viewer itself on every platform:

```dart
PDFView(
  filePath: path,
  onTap: () {
    // e.g. toggle chrome / app bar
  },
)
```

To know where the tap was, use `onPageTap`. It is called together with `onTap` when the tap is
on a page; a tap beside or between the pages only calls `onTap`
([#113](https://github.com/endigo/flutter_pdfview/issues/113)):

```dart
PDFView(
  filePath: path,
  // In PDF points from the top left corner of the page as shown, whatever the zoom.
  onPageTap: (int pageIndex, Offset position) => debugPrint('$pageIndex: $position'),
)
```

Do **not** rely on `gestureRecognizers` with a `TapGestureRecognizer` for taps.
Flutter’s platform-view gesture arena often never delivers `onTap` for embedded
native views ([#133](https://github.com/endigo/flutter_pdfview/issues/133)).
Keep `gestureRecognizers` for parent-scroll conflicts (below).

## Using PDFView inside a scrollable widget

When a `PDFView` is embedded in a scrollable parent (`SingleChildScrollView`,
`ListView`, `PageView`, ...), the parent can claim drag gestures before they
reach the native view, so swiping inside the PDF does not work — most notably
on iOS ([#265](https://github.com/endigo/flutter_pdfview/issues/265)). Pass an
`EagerGestureRecognizer` to let the PDF view consume gestures within its bounds:

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

PDFView(
  filePath: path,
  gestureRecognizers: {
    Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
  },
)
```

## Render quality ([#158](https://github.com/endigo/flutter_pdfview/issues/158))

**iOS (PDFKit)** draws PDF content as vectors at the screen scale. Text and line art
should stay sharp when zooming. This plugin sets the platform view’s
`contentScaleFactor` / layer `contentsScale` to the native display scale so
Flutter embedding never leaves the layer at 1×.

**Web, desktop, `flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust`** draw the visible part
of each page again at the new zoom, so text stays sharp. The knobs below do not apply.

**Android, default engine (`androidx.pdf`)**: rendering, tiling and caching are
managed by Android's own renderer; the knobs below do not apply.

**Android, `flutter_pdfview_android_pdfium` (AndroidPdfViewer + Pdfium)**
rasterizes each page into bitmap tiles:

| Knob | What it does | Cost |
|:-----|:-------------|:-----|
| `useBestQuality: true` (default) | ARGB_8888 tiles instead of RGB_565 | ~2× bitmap memory vs 565 |
| `enableAntialiasing: true` (default) | `FILTER_BITMAP` / AA when drawing tiles | Negligible |
| `enableRenderDuringScale: true` (default) | Re-render tiles during pinch zoom | More CPU while pinching |
| `thumbnailRatio` (default `0.8`) | Resolution of the full-page preview shown before high-res tiles arrive | Memory ∝ ratio² |

On high-DPI devices the plugin also raises AndroidPdfViewer’s page-part cache
slightly (still capped) so fewer tiles fall out of cache after zoom — the common
“only part of the page is clear” report.

**Hard limits (not a bug in this plugin):**

- Tile spatial resolution matches the **view size in pixels**, not print DPI.
  Small text on a phone-sized view will never look like a desktop PDF reader
  without a different engine (supersampling / MuPDF / Android `PdfRenderer` at
  higher scale). That would multiply memory and is intentionally not enabled by
  default.
- AndroidPdfViewer’s tile size / cache are process-wide statics; `thumbnailRatio`
  from the first (or latest) view construction wins for the process.

For the sharpest Android preview without a huge memory hit:

```dart
PDFView(
  filePath: path,
  useBestQuality: true,          // default
  enableAntialiasing: true,    // default
  enableRenderDuringScale: true, // default
  thumbnailRatio: 1.0,           // full-page preview at 1:1 (more RAM)
)
```

## AcroForm / fillable form fields

This plugin is a **viewer**, not a form editor. Platform behavior:

| Platform | Engine | Annotation / form field painting |
|:---------|:-------|:---------------------------------|
| Android  | Android's PDF renderer (default, via `androidx.pdf`) or Pdfium (via [AndroidPdfViewer](https://github.com/barteksc/AndroidPdfViewer) in `flutter_pdfview_android_pdfium`) | Widget appearance streams (`/AP`) are painted. Neither regenerates appearances from `/V` + `/DA` the way Adobe Reader does. |
| iOS      | PDFKit | Uses the system renderer; typically more tolerant of incomplete appearances. |
| Web, desktop, `flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust` | Our Rust engine, on hayro | Appearance streams are painted, and missing ones are drawn for text fields, lists, check boxes, radio buttons and push buttons. Signature fields without one stay empty. |

**Implication:** if a PDF’s form field has a missing, empty, or **broken** `/AP` entry, Android can omit that field even when Adobe shows it. A common producer-side failure mode (seen with PDFBox + incremental saves / digital signing) is an object-number collision where the field’s `/AP` indirect reference is later reused for an XRef stream — the field value is still in the file, but the appearance object is no longer valid. See [#303](https://github.com/endigo/flutter_pdfview/issues/303).

**Producer workarounds** (fix generators such as Apache PDFBox):

1. After setting values, generate valid appearance streams (PDFBox: `setValue` / appearance generation; avoid leaving fields without a usable `/AP`).
2. Prefer a full rewrite save when possible; after incremental updates (especially signing), re-check that each field’s `/AP` still resolves to a Form XObject, not an XRef or other object.
3. Flatten fields when interactivity is not required (`PDAcroForm.flatten()`), so values become normal page content.
4. Optionally set `/NeedAppearances true` on the AcroForm dictionary — some viewers honor it; **Pdfium generally still requires a real appearance stream** for reliable display.

There is no plugin API that can repair malformed form appearances without embedding a full PDF rewrite stack (out of scope for this viewer).

## BackdropFilter / ColorFiltered over PDFView (iOS)

On mobile, `PDFView` is a **platform view** (`UiKitView` on iOS, hybrid composition on
Android). On the web and desktop, and with the Rust engines for
[Android](#android-engines) and [iOS](#ios-engines), it is an ordinary widget, and none of this
applies. Flutter composites native views outside the normal Flutter layer
tree, so some widgets that sample or recolor the scene **do not apply to the
PDF pixels** — especially on iOS.

| Widget | iOS platform view | Notes |
|:-------|:-----------------:|:------|
| `ColorFiltered` / `ShaderMask` | ❌ not supported | Official Flutter limitation |
| `BackdropFilter` | ⚠️ partial | Supported with restrictions; needs a recent Flutter |

This is **not a bug in flutter_pdfview**. Flutter documents it under
[iOS platform view composition limitations](https://docs.flutter.dev/platform-integration/ios/platform-views#composition-limitations):
`ShaderMask` and `ColorFiltered` are unsupported; `BackdropFilter` works only
within the constraints of the
[iOS Platform View Backdrop Filter design](https://flutter.dev/go/ios-platformview-backdrop-filter-blur).

**Workarounds**, if your app does not use [`flutter_pdfview_ios_rust`](#ios-engines):

1. **Color inversion / dark pages** — Prefer the plugin API instead of wrapping
   the view in `ColorFiltered`:
   - Every platform: `colorMode: PdfColorMode.dark` (or `PdfColorMode.system` to
     follow the app `Theme`). Luminance-preserving invert keeps photos recognizable.

2. **Blur / glass under a sheet** — Place the `BackdropFilter` so it samples
   Flutter-drawn content (not only the hole where the native PDF sits), use a
   semi-transparent `barrierColor` / scrim, or capture a static preview with
   `PDFViewController.getScreenshot` and blur that `Image` with Flutter widgets.

3. **Static filtered preview** — For a one-shot recolor (e.g. thumbnail), take a
   screenshot and wrap the resulting image:

```dart
// A full path: a bare file name fails. getTemporaryDirectory is from path_provider.
final Directory dir = await getTemporaryDirectory();
final String path = await controller.getScreenshot('${dir.path}/preview.png');
// Then:
ColorFiltered(
  colorFilter: const ColorFilter.mode(Colors.grey, BlendMode.saturation),
  child: Image.file(File(path)),
);
```

Wrapping `PDFView` itself in `ColorFiltered` will keep painting a solid tint
*under* the native view on iOS while leaving the PDF contents unchanged
([#213](https://github.com/endigo/flutter_pdfview/issues/213)).

## Full example

Basic viewer (password, color mode, layout). For a complete reader (page slider,
zoom, search, password prompt), see the example app's
[`ReaderScreen`](example/lib/src/reader_screen.dart); its **Playground** shows every
option live, with the code for the current settings.

```dart
PDFView(
  source: const PdfSource.asset('assets/manual.pdf'),
  enableSwipe: true,
  // Everywhere except Android's default engine, which scrolls vertically.
  swipeHorizontal: true,
  autoSpacing: false,
  pageFling: false,
  showScrollIndicators: true,
  colorMode: PdfColorMode.system, // follows Theme brightness
  backgroundColor: Theme.of(context).colorScheme.surface,
  // Optional: inter-page gap when autoSpacing is true (dp / points).
  // spacing: 12,
  onRender: (_pages) {
    setState(() {
      pages = _pages;
      isReady = true;
    });
  },
  onError: (error) {
    print(error.toString());
  },
  onPageError: (page, error) {
    print('$page: ${error.toString()}');
  },
  onViewCreated: (PDFViewController pdfViewController) async {
    _controller.complete(pdfViewController);
    // Animates on web, desktop and the PDFium engine; ignored elsewhere.
    // await pdfViewController.setPage(2, withAnimation: true);
  },
  onPageChanged: (int? page, int? total) {
    print('page change: $page/$total');
  },
  onLoadComplete: (int? pages) {
    print('# of pages: $pages');
  },
  onDraw: (double xOffset, double yOffset, double scale) {
    print('onDraw');
  },
),
```

Text-layer sketch (always gate on support):

```dart
onViewCreated: (PDFViewController c) async {
  if (!await c.isTextLayerSupported()) return;
  final matches = await c.searchText('invoice');
  // nextMatch / previousMatch / clearSearch …
},
onSearchResultChanged: (index, total) { /* highlight chrome */ },
onTextSelectionChanged: (text) { /* selection chrome */ },
enableTextSelection: true,
enableCopy: false, // hide copy / share / look-up in the selection menu
```

## Migrating from 1.x

*On the docs site: [Migrating from 1.x](https://endigo.github.io/flutter_pdfview/start/migrating/)*

1. **Flutter, Dart and Android requirements.** Requires Flutter >= 3.44.0,
   Dart >= 3.12.0, AGP >= 8.9.1, `compileSdk 36`, `compileSdkExtension 19`, and
   `minSdkVersion 28` ([Platform setup](#platform-setup)), or add
   [`flutter_pdfview_android_rust`](#android-engines) to support Android 7.0+.
2. **Pages follow your theme.** `colorMode` defaults to `PdfColorMode.system`, so a
   dark app theme now shows dark pages. Pass `colorMode: PdfColorMode.light` for
   the 1.x look. Replace `nightMode: true` with `colorMode: PdfColorMode.dark`
   and remove any `nightMode: false` arguments.
3. **iOS applies settings changed on rebuild** (`enableSwipe`, `pageFling`,
   `colorMode`, `backgroundColor`, `password`, zoom limits, `pageAlignment`,
   `preventLinkNavigation`). 1.x ignored them on iOS.
4. **Android's default engine scrolls vertically only.** `swipeHorizontal`,
   `pageFling` and `pageSnap` need an opt-in engine, as do the PDFium quality
   settings.
5. **iOS 13** is the minimum.
6. **`fitEachPage` was removed.** Delete the argument from `PDFView` calls and
   remove any reads of the property.
7. **Optional:** replace copy-the-asset-to-a-file code with
   `PdfSource.asset(...)`, and hand-rolled downloads with `PdfSource.network(...)`.

The [CHANGELOG](CHANGELOG.md) lists every change.

## Troubleshooting

*On the docs site: [Troubleshooting](https://endigo.github.io/flutter_pdfview/help/troubleshooting/)*

**Nothing shows, or the view stays blank.** Add an `onError` callback first:
every engine reports why a document did not open (file not found, asset not
listed in `pubspec.yaml`, not a PDF, password needed, HTTP status).

**Android build fails mentioning `androidx.pdf`, `minSdkVersion` or
`compileSdkExtension`.** Apply the [Android setup](#platform-setup).

**Android: a network document opens in debug, but not in the released app.** Add the
internet permission to the main manifest; see [Platform setup](#platform-setup).

**Android: "Trying to create a platform view of unregistered type:
plugins.endigo.io/pdfview".** The app is running without the plugin registered; the
PDF is not the cause. Most often the package was added while the app was running. Stop
the app, run `flutter clean`, then `flutter run`: hot reload and hot restart are not
enough. If your activity overrides `configureFlutterEngine`, call
`super.configureFlutterEngine(flutterEngine)`, which registers the plugins. A
`FlutterEngine` you create yourself registers them too, unless you pass `false` for
`automaticallyRegisterPlugins`; then call
`GeneratedPluginRegistrant.registerWith(flutterEngine)`.

**Swiping does not work inside a `ListView`, `PageView` or scroll view.** The
parent claims the gesture first. See
[Using PDFView inside a scrollable widget](#using-pdfview-inside-a-scrollable-widget).

**`onTap` on a `GestureDetector` around the PDF never fires.** Use `PDFView.onTap`;
see [Detecting taps](#detecting-taps-ontap).

**A password-protected PDF does not open on an Android 9–10 device.** The default
engine can only open protected files on Android 15, or Android 11+ with the PDF
system update; elsewhere `onError` says so. Add
[another engine](#android-engines) if you need them there.

**`searchText` throws `UnsupportedError`.** That device or engine has no text
layer. Check `isTextLayerSupported()` before showing search UI.

**`ColorFiltered`, `ShaderMask` or `BackdropFilter` have no effect on iOS.** This
is a Flutter platform-view limit. They work with the [Rust engine](#ios-engines); see also
[the workarounds](#backdropfilter--colorfiltered-over-pdfview-ios).

**Form fields are missing on Android.** Usually a broken appearance stream in the
PDF; see [AcroForm / fillable form fields](#acroform--fillable-form-fields).

## Limitations

- **Nothing is written into the PDF:** [highlights and markers](#highlights-and-markers) are drawn
  on top and kept by your app, and annotations already in the document cannot be edited.
  Forms display, but values cannot be entered or saved.
- **Navigation controls are optional.** Place [the scrubber and zoom menu](#reader-controls-and-saved-pages) where they fit your app.
- **PDF only.**
- **iOS, right-to-left pairs of pages with different sizes:** PDFKit draws them in the wrong
  places when they scroll vertically, or with `animatePageChanges: false`. Pages of the same
  size are right, and so is the normal horizontal paging.
- **Zoomed pages on the PDFium engine:** with `animatePageChanges: false`, a zoomed page is
  dragged into the next one as before.
- **[Pages as images](#pages-as-images)** do not work with the PDFium engine.
- **Platform view:** some Flutter effects do not apply to the native view on iOS
  ([details](#backdropfilter--colorfiltered-over-pdfview-ios)).

## How it is built

- **iOS (13.0+):** [PDFKit](https://developer.apple.com/documentation/pdfkit), in Swift.
- **Android (9.0+):** Jetpack [`androidx.pdf`](https://developer.android.com/jetpack/androidx/releases/pdf)
  (`pdf-viewer`, `pdf-document-service`) on Android's own PDF renderer, in Kotlin.
  The opt-in `flutter_pdfview_android_pdfium` package uses
  [AndroidPdfViewer](https://github.com/barteksc/AndroidPdfViewer) (via
  `com.github.marain87:AndroidPdfViewer`) and supports Android 5.0+.
- **Web, macOS, Windows, Linux, and phones with `flutter_pdfview_android_rust` or
  `flutter_pdfview_ios_rust`:** [hayro](https://github.com/LaurenzV/hayro), in Rust, as a native library or WebAssembly, with a viewer in Dart (`flutter_pdfview_rust`).
- **Federated:** all of them talk to Dart through `flutter_pdfview_platform_interface`, which
  other platform implementations can build on.

## Future plans

See the [roadmap](https://endigo.github.io/flutter_pdfview/project/roadmap/).

## Support

<p align="center">
<a  href="https://www.buymeacoffee.com/endigo" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/lato-blue.png" alt="Buy Me A Coffee" height=60 ></a>
</p>

<p align="center">
    <a href="https://www.paypal.com/cgi-bin/webscr?cmd=_s-xclick&hosted_button_id=98DC9WJ8782WW&source=url" target="_blank">
   <img height=60 src="https://www.paypalobjects.com/en_US/i/btn/btn_donateCC_LG.gif" border="0" name="submit" title="PayPal - The safer, easier way to pay online!" alt="Donate with PayPal button" >
    </a>
</p>

## Star History

<a href="https://www.star-history.com/?repos=endigo%2Fflutter_pdfview&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=endigo/flutter_pdfview&type=date&theme=dark&legend=top-left&sealed_token=S1XP4ji8L4z53VPV5FGMdzk3yCvYUaH9uBFonXTPmBmtYYHnT56eK11PoHhF4Ddyag11KmOKj1fhkCWcr2mvTkUn8hWeAmfCm2Ecnow8IYstEsirfXUII2Uu2iETsve4HVUUfJMaJli_Vcd4-T8qTUvm_lYlfNkaTLd5GIvMh3As1CBaGN3o-fHAtKof" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=endigo/flutter_pdfview&type=date&legend=top-left&sealed_token=S1XP4ji8L4z53VPV5FGMdzk3yCvYUaH9uBFonXTPmBmtYYHnT56eK11PoHhF4Ddyag11KmOKj1fhkCWcr2mvTkUn8hWeAmfCm2Ecnow8IYstEsirfXUII2Uu2iETsve4HVUUfJMaJli_Vcd4-T8qTUvm_lYlfNkaTLd5GIvMh3As1CBaGN3o-fHAtKof" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=endigo/flutter_pdfview&type=date&legend=top-left&sealed_token=S1XP4ji8L4z53VPV5FGMdzk3yCvYUaH9uBFonXTPmBmtYYHnT56eK11PoHhF4Ddyag11KmOKj1fhkCWcr2mvTkUn8hWeAmfCm2Ecnow8IYstEsirfXUII2Uu2iETsve4HVUUfJMaJli_Vcd4-T8qTUvm_lYlfNkaTLd5GIvMh3As1CBaGN3o-fHAtKof" />
 </picture>
</a>

## Developer

- [endigo](https://github.com/endigo)
