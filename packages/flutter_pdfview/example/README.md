# flutter_pdfview showcase

Try five ways to read *A day on the coast*, a five-page picture book in English
and Arabic. The example app also includes a full reader, document sources,
search, passwords and a playground for trying individual options.

| Animated reader | Custom controls | RTL reader |
|---|---|---|
| ![The lighthouse at sunrise with playback controls](https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/story.png) | ![Page two with the page slider and one saved bookmark](https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/controls.png) | ![The Arabic story with mirrored page navigation](https://raw.githubusercontent.com/endigo/flutter_pdfview/main/doc/screenshots/ios/rtl.png) |

## Run

From the repository root (a pub workspace):

```bash
flutter pub get
cd packages/flutter_pdfview/example
flutter run
```

With an optional Android engine, tell the app which one it is, so that it offers what the engine can do:
`flutter run --dart-define=PDFVIEW_ENGINE=rust` (or `pdfium`).

## What's inside

| Screen | File | Shows |
|---|---|---|
| **Animated reader** | [story_reader.dart](lib/src/story_reader.dart) | Press play to advance every six seconds. Swipe to take over, or tap the page to hide and restore the controls. |
| **Custom controls** | [controls_reader.dart](lib/src/controls_reader.dart) | Drag to preview, release to jump. Bookmark pages and find them in the thumbnail grid during this session. Try pinch zoom and dark pages. |
| **Two-page reader** | [spread_reader.dart](lib/src/spread_reader.dart) | See two pages at once on tablets, unfolded phones and wide windows. The pages stay clear of the hinge, and folding or turning the device keeps your place. Show the cover on its own or pair it with page 2. |
| **Page flip reader** | [flip_reader.dart](lib/src/flip_reader.dart) | Drag, tap or use the arrows to turn the pages like a printed book, two at a time where there is room. The turning page is drawn from pictures, and the PDF pages come back when it lands. |
| **RTL reader** | [story_reader.dart](lib/src/story_reader.dart) | Swipe right to advance through the Arabic edition. The buttons, progress bar and thumbnail grid follow the reading direction. |
| **Reader** | `lib/src/reader_screen.dart` | A full reader: page slider, go to page, zoom buttons, contents, find in document with match navigation, screenshots, tap to hide the controls, an error state and a password prompt with retry. **Display settings** switches between one and two pages, scroll direction, reading direction, fit, and light, dark and sepia pages, and turns off what the engine cannot do |
| **Page grid** | [pages_screen.dart](lib/src/pages_screen.dart) | Every page as a `PdfPageThumbnail`, drawn without a viewer. Tap one to open the reader there |
| **Open from anywhere** | `lib/src/sources_screen.dart` | `PdfSource.asset`, `.network` (any URL you paste), `.file`, `.uri` and `.bytes`, each with the code to copy |
| **Searchable text** | Reader + `assets/demo-text.pdf` | Search, selection, and the copy controls. Search is offered only where `isTextLayerSupported()` is `true` |
| **Password-protected** | Reader + `assets/demo-protected.pdf` | `onPasswordRequired`, `unlock()`, retrying a wrong password. The demo password is `hunter2` |
| **Document with links** | Reader + `assets/demo-link.pdf` | Links opening in the browser |
| **Document with contents** | Reader + `assets/demo-outline.pdf` | `getOutline()` in [contents_panel.dart](lib/src/contents_panel.dart): tap an entry to jump to its page |
| **Landscape pages** | Reader + `assets/demo-landscape.pdf` | The fit modes on wide pages |
| **Text without its font** | Reader + `assets/demo-fonts.pdf` | Chinese, Hindi and Thai drawn with fonts that the app supplies in [demo_fonts.dart](lib/src/demo_fonts.dart), where the engine needs them |
| **Broken file** | Reader + `assets/corrupted.pdf` | `onError` and an error screen instead of a blank view |
| **Playground** | `lib/src/playground_screen.dart` | Every `PDFView` option as a live control, grouped into "live" and "on creation", with a counter showing when the native view is recreated; a log of every callback; and the `PDFView(...)` code for the current settings |

Tap the code icon in any of these readers for a copyable snippet.
[showcase_screen.dart](lib/src/showcase_screen.dart) contains the shared picker,
asset paths and snippets.

### Choosing a paging approach

For the short picture book, a Flutter `PageView.builder` creates a native
`PDFView` for each visible page. `defaultPage` selects the page, and
`IgnorePointer` gives Flutter the swipe gesture. Setting `Directionality` to
RTL reverses the swipe while preserving PDF page indices. This also lets
Flutter animate page turns across engines and skip the animation when the
device requests reduced motion.

`PDFView` can do this by itself too: `pageMode` shows two pages side by side and
`rtl` reverses the pages. The readers above use Flutter's widgets because Android's
default engine cannot page sideways, and because they add a hinge, a cover on its own
or a page flip.

For a long document, pinch zoom or text selection, follow **Custom controls**.
One native view handles scrolling, and `onPageChanged` keeps the slider and
bookmarks in sync. The thumbnails are bundled previews of this book. Supply
matching previews if you change the document. `setPage(withAnimation: true)` animates on the web, desktop and the optional
Android engines.

### Patterns worth copying

- **Gate text features on support.** The reader calls
  `controller.isTextLayerSupported()` in `onViewCreated` and only enables search
  when it returns `true`. Search methods throw `UnsupportedError` where there is
  no text layer.
- **Keep the PDF view's size stable.** Controls fade over the page instead of
  resizing it, so the native view never has to re-fit while reading.
- **Gate contents the same way.** `isOutlineSupported()` tells an engine that cannot
  read contents from a document that has none.
- **Recreate the view for creation-time options.** `fitPolicy` (and spacing,
  horizontal paging, scroll indicators) apply when the native view is created,
  so the reader puts them in the `PDFView`'s `key`.

## Tests

```bash
cd packages/flutter_pdfview/example

# Widget tests for the screens, with the native viewer mocked
flutter test

# The real native viewers, end to end (needs a device or emulator)
flutter test integration_test/sources_test.dart
flutter test integration_test/password_test.dart
flutter test integration_test/text_layer_test.dart
flutter test integration_test/layout_test.dart   # two pages, right to left, fit
flutter test integration_test/landscape_test.dart   # iPhone only
flutter test integration_test/page_tap_test.dart
flutter test integration_test/outline_test.dart
flutter test integration_test/pdf_document_test.dart   # pages drawn without a viewer

# Run the 2.4 reader checks separately from the annotation suite.
# For optional Android engines add --dart-define=PDFVIEW_ENGINE=rust or pdfium.
flutter test integration_test/reader_test.dart

# The combined CI suite
flutter test integration_test/all_suites.dart
```

Fixtures:

- `assets/demo-protected.pdf`: built with `scripts/make_protected_pdf.py`
- `assets/demo-outline.pdf`: built with `scripts/make_outline_pdf.py` (contents, and rotated,
  cropped and wide pages)
- `assets/demo-fonts.pdf`: built with `scripts/make_fonts_pdf.py`. The fonts in `assets/fonts` are Noto fonts,
  under the [SIL Open Font License](assets/fonts/OFL.txt)
- `assets/demo-text.pdf`: built with `scripts/make_text_pdf.py` (known pages and words)
- The two editions and their thumbnails are bundled with the app. To regenerate
  them on macOS, run `uv run scripts/make_story.py` from the repository root.
