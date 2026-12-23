---
title: Navigating and zooming
description: Drive pages and zoom from Dart with PDFViewController.
---

`onViewCreated` hands you a `PDFViewController`. It, together with `onPageChanged`, is all
you need for your own page slider, "go to page" field or zoom buttons:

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

Page indexes start at zero. `setPage(page, withAnimation: true)` slides to the page on the
Rust and PDFium engines, the web and desktop; elsewhere it jumps.

## Zoom scale

`minZoom` and `maxZoom` are relative to the fitted page on every platform: `1.0` is fitted
per `fitPolicy`. So are `getScale` and `setScale`, **except with PDFKit on iOS**. There they use PDFKit's
own scale, where `1.0` is one logical pixel per PDF point and a fitted page has another value.

- Multiplying what `getScale` returns works everywhere.
- To go to a fixed zoom, such as 200%, multiply by `getFitScale()`, which is 1 except with PDFKit:
  `setScale(2 * await controller.getFitScale())`. With PDFKit, rotating or resizing the view
  changes it, so ask when the zoom is chosen.
- `setScale` stays within the zoom limits, except on the PDFium engine.
- `setZoomLimits(minZoom, midZoom, maxZoom)` changes the limits after the view is created.

## Position

`getPosition` and `setPosition` read and move the top left corner of the document relative to
the view. `onDraw(xOffset, yOffset, scale)` reports every change.

See [PDFViewController](/reference/controller/) for every method.
