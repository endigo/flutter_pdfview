---
title: Taps and gestures
description: Detect taps and their place on the page, and use PDFView inside scrolling widgets.
---

## Taps

For a reliable single-tap callback, use `onTap`. The viewer itself delivers it, on every
platform:

```dart
PDFView(
  source: source,
  onTap: () {
    // e.g. toggle the app bar
  },
)
```

### Where the tap was

`onPageTap` is called together with `onTap` when the tap is on a page. A tap beside or between
the pages only calls `onTap` ([#113](https://github.com/endigo/flutter_pdfview/issues/113)).
With `onAnnotationTap` set, a tap on a [highlight or marker](/guides/annotations/) calls
`onAnnotationTap` instead of `onPageTap`. On Android and iOS, a tap within 8 points of one
counts too:

```dart
PDFView(
  source: source,
  // In PDF points from the top left corner of the page as shown, whatever the zoom.
  onPageTap: (int pageIndex, Offset position) => debugPrint('$pageIndex: $position'),
)
```

:::caution
Do not rely on a `TapGestureRecognizer` in `gestureRecognizers`, or a `GestureDetector`
around the view. Flutter's platform-view gesture arena often never delivers `onTap` to an
embedded native view ([#133](https://github.com/endigo/flutter_pdfview/issues/133)).
:::

`enableDoubleTap: false` turns off zooming with a double tap. On Android's default engine it
also turns off zooming by dragging after a double tap. A double click with a mouse still
selects a word.

With the Rust viewer (web, desktop, `flutter_pdfview_android_rust` and `flutter_pdfview_ios_rust`), a tap is reported about
300 ms late where a double tap would do something: for touches, which zoom, and for mouse clicks
on text, which select a word. Everywhere else it is reported at once, and two quick taps count as
two. If your app acts on taps, such as placing markers, `enableDoubleTap: false` removes the
wait for touches.

## Links

Links to other pages of the document scroll there, and `http` and `https` links open in the
browser, by themselves. Every link outside the document is also reported to `onLinkHandler`.
Other schemes, such as `mailto:` and `tel:`, never open by themselves: open them in
`onLinkHandler` if your app wants to, after checking them, since the document chose them. To
handle web links in your app too, pass `preventLinkNavigation: true`:

```dart
PDFView(
  source: source,
  preventLinkNavigation: true,
  onLinkHandler: (String? uri) {
    final Uri? url = uri == null ? null : Uri.tryParse(uri);
    if (url != null && const {'http', 'https', 'mailto'}.contains(url.scheme)) launchUrl(url);
  },
)
```

## Inside a scrollable widget

When a `PDFView` sits in a scrollable parent (`SingleChildScrollView`, `ListView`,
`PageView`, ...), the parent can claim drag gestures before they reach the native view, so
swiping inside the PDF does not work, most of all on iOS ([#265](https://github.com/endigo/flutter_pdfview/issues/265)). Pass an
`EagerGestureRecognizer` to let the PDF view take gestures within its bounds:

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

PDFView(
  source: source,
  gestureRecognizers: {
    Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
  },
)
```

`enableSwipe: false` stops the reader from scrolling or paging by hand; the controller can still
move the document.
