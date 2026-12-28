## Unreleased

- The Rust viewer starts drawing as soon as a document opens and the view has a size. The first
  page no longer waits for the next frame to start rendering.
- The Rust engine draws zero-length lines and dashed outlines correctly and respects hidden
  layers on annotations.

## 0.1.2

- Chinese text whose font is not in the PDF shows all of its characters. The first such document on a
  device takes longer to open, while the engine makes a copy of the system's font that it can read
- Hindi and Thai in form fields and notes are shaped correctly
- Pages draw in about a quarter less time, and turning to the next page is almost instant

## 0.1.1

- Add an example that puts a color filter on a document, and a link to the
  [documentation](https://endigo.github.io/flutter_pdfview/platforms/ios/)
- No code changes

## 0.1.0

Initial release: the Rust engine and Flutter viewer of `flutter_pdfview_rust`, as an opt-in
iOS implementation of `flutter_pdfview`.

- The same viewer as on the web, desktop and Android with `flutter_pdfview_android_rust`
- Flutter effects such as `ColorFiltered` and `Opacity` apply to the document
- Apps download a checksummed library while they are built, so they do not need Rust
