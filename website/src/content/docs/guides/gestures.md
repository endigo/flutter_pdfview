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
the pages only calls `onTap` ([#113](https://github.com/endigo/flutter_pdfview/issues/113)):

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

## Links

Links in the document open by themselves. To handle them in your app instead, pass
`onLinkHandler`, and `preventLinkNavigation: true` to keep the viewer from following them:

```dart
PDFView(
  source: source,
  preventLinkNavigation: true,
  onLinkHandler: (String? uri) => launchUrlString(uri!),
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
