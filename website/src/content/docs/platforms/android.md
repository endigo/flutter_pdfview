---
title: Android engines
description: The default androidx.pdf engine, and the opt-in Rust and PDFium engines, compared.
---

Since 2.0, Android renders PDFs with **Android's own PDF engine** through Jetpack
[`androidx.pdf`](https://developer.android.com/jetpack/androidx/releases/pdf), so your app does
not ship PDFium. It also brings the [text layer](/guides/text-layer/) to Android. It needs
Android 9 (API 28) and `compileSdkExtension 19`; see
[Platform setup](/start/installation/#platform-setup).

Two other engines are opt-in. Choose one if your app needs **horizontal paging**
(`swipeHorizontal`, `pageFling`, `pageSnap`), **right-to-left** reading, or must run on
**older Android versions**:

- **`flutter_pdfview_android_rust`**: the same engine and viewer as on the
  [web and desktop](/platforms/web-desktop/). It has the text layer on every Android version it
  supports, so your app behaves the same everywhere.
- **`flutter_pdfview_android_pdfium`**: the engine `flutter_pdfview` 1.x used.

Add **one** of them next to `flutter_pdfview`:

```yaml title="pubspec.yaml"
dependencies:
  flutter_pdfview: ^2.5.0
  flutter_pdfview_android_rust: ^0.1.2
  # or: flutter_pdfview_android_pdfium: ^1.2.0
```

Nothing else changes in your code, and other platforms are unaffected.

## Compared

| | Default (`androidx.pdf`) | `flutter_pdfview_android_rust` | `flutter_pdfview_android_pdfium` |
|---|---|---|---|
| Minimum Android | 9 (API 28) | 7.0 (API 24) | 5.0 (API 21) |
| Bundled native PDF libraries | None | 4–7 MB per CPU architecture | PDFium, several MB per CPU architecture |
| Text layer (search, selection, copy control) | ✅ on Android 15+, or Android 11+ with the PDF system update; ❌ on Android 9–10 | ✅ | ❌ (`UnsupportedError`) |
| Password-protected PDFs | ✅ on Android 15+, or Android 11+ with the PDF system update; on Android 9–10 `onError` explains why it cannot open them | ✅ | ✅ |
| Horizontal paging (`swipeHorizontal`, `pageFling`, `pageSnap`) | ❌ vertical only | ✅ | ✅ |
| Two pages side by side (`pageMode`) | ✅ | ✅ | ❌ |
| Right to left (`rtl`) | ❌ | ✅ | ❌ |
| Contents (`getOutline`) | ❌ (`UnsupportedError`) | ✅ | ✅ without `target` and `uri` |
| [Pages as images](/guides/pages-as-images/) (`PdfDocument`, `PdfPageThumbnail`) | ✅ | ✅ | ❌ (`PdfDocumentError.unsupported`) |
| `thumbnailRatio`, `useBestQuality`, `enableAntialiasing`, `enableRenderDuringScale` | Ignored (managed by Android) | Ignored | ✅ |
| `setPage(withAnimation:)` | Ignored | ✅ | ✅ |
| Drawn as | Platform view | Flutter widget | Platform view |

## Speed, memory and size

Lower is better, and the best of each row is bold:

| | Default (`androidx.pdf`) | `flutter_pdfview_android_rust` | `flutter_pdfview_android_pdfium` |
|---|---|---|---|
| Open a 36-page guide | 350 ms | 132 ms | **115 ms** |
| Open 1000 pages of text | 1033 ms | **132 ms** | 133 ms |
| Open a scan (300 dpi) | 583 ms | 368 ms | **215 ms** |
| Open detailed vector drawings | 2000 ms | **716 ms** | 967 ms |
| Jump to a page, 1000 pages of text | 96 ms | 138 ms | **78 ms** |
| Jump to a page, scan | 541 ms | 330 ms | **179 ms** |
| Zoom in, scan | 730 ms | 594 ms | **98 ms** |
| Memory, 1000 pages of text | 222 MB | **196 MB** | 243 MB |
| Memory, scan | 289 MB | **255 MB** | 507 MB |
| Example app for arm64 | **17.1 MB** | 21.4 MB | 28.8 MB |

Measured with 2.2.0 in release mode on one phone, a Redmi Note 10 with Android 12: the median of
three runs, from the request until the page is sharp on screen. Memory is that of the whole app.
The default engine uses the PDF renderer of the phone's Android version, so it can be faster or
slower on other phones. All three scrolled smoothly, with 1–5% of the frames late.

## Render quality

The default and Rust engines manage rendering themselves: the Rust engine draws the visible part
of each page again at the new zoom, so text stays sharp. The PDFium engine draws each page into
bitmap tiles, with these settings ([#158](https://github.com/endigo/flutter_pdfview/issues/158)):

| Setting | What it does | Cost |
|:-----|:-------------|:-----|
| `useBestQuality: true` (default) | ARGB_8888 tiles instead of RGB_565 | About twice the bitmap memory |
| `enableAntialiasing: true` (default) | Filters bitmaps when drawing tiles | Negligible |
| `enableRenderDuringScale: true` (default) | Draws tiles again during pinch zoom | More CPU while pinching |
| `thumbnailRatio` (default `0.8`, in `(0, 1]`) | Resolution of the page preview shown before sharp tiles arrive | Memory grows with its square |

On high-density screens the plugin also raises the PDFium viewer's tile cache slightly, still
capped, so fewer tiles fall out of it after a zoom. Tile resolution follows the view's size in
pixels, not print resolution, and the tile size and cache are shared by every view in the app:
the `thumbnailRatio` of the latest view wins.

## Troubleshooting

See [Troubleshooting](/help/troubleshooting/) for build errors mentioning `androidx.pdf`, and the
"unregistered type" error.
