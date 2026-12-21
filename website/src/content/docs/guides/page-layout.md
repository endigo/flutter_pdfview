---
title: Page layout
description: Two pages side by side, sideways paging, right-to-left reading and fit policies.
---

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

- **One page per screen:** `swipeHorizontal: true` with `fitPolicy: FitPolicy.BOTH` shows one
  whole page and turns to the next with a swipe. `pageFling` and `pageSnap` keep it from
  stopping between two pages.
- **Two pages:** `PdfPageMode.double` always shows two, `PdfPageMode.auto` only where there is
  room, following rotation, folding and window size. Pages are paired from the start of the
  document: 1 and 2, 3 and 4. `fitPolicy` fits the pair.
- **The current page of a pair** is its first page after a swipe or scroll. After `setPage` or
  a search match it is the page you went to, until the reader moves to another pair.
- **Right to left:** with `rtl: true` and `swipeHorizontal`, page 1 is at the right and the
  next page comes in from the left. In a pair, the earlier page is on the right. Page indexes
  stay the same. The option does not follow `Directionality`.
- **No sliding:** `animatePageChanges: false` shows the next page at once when the reader
  swipes sideways. `setPage` has its own `withAnimation`.

All of these except `fitPolicy` and `swipeHorizontal` can change while the document is open.

## Fit policies

| `fitPolicy` | Fits |
|---|---|
| `FitPolicy.WIDTH` (default) | The page width to the view |
| `FitPolicy.HEIGHT` | The page height to the view |
| `FitPolicy.BOTH` | The whole page, or pair of pages |

## Engine support

| | Android default | Android Rust | Android PDFium | iOS | Web and desktop |
|---|:-:|:-:|:-:|:-:|:-:|
| `swipeHorizontal`, `pageFling` | ❌ | ✅ | ✅ | ✅ | ✅ |
| `pageSnap` | ❌ | ✅ | ✅ | ❌ | ✅ |
| `pageMode` | ✅ | ✅ | ❌ | ✅ | ✅ |
| `rtl` | ❌ | ✅ | ❌ | ✅ | ✅ |
| `animatePageChanges` | ❌ | ✅ | ✅ | ✅ | ✅ |

An engine that cannot do `pageMode` or `rtl` ignores it and says so once in the log. Check
`getCapabilities()` to [offer only what works](/guides/reader-controls/#viewer-capabilities).

:::note[iOS]
On iOS, two pages side by side and right-to-left pages always turn page by page when
`swipeHorizontal` is set, also with `pageFling: false`. Before iOS 27, where PDFKit cannot
slide pairs, the next pair appears at the end of the swipe, as with
`animatePageChanges: false`.
:::
