## 0.1.3

For `flutter_pdfview` 2.11.0.

- Uses much less memory for scans, large drawings and large files
- The engine library is about 14% smaller on iPhones
- The first page starts to draw as soon as the document is open and the view has a size, without waiting
  for the next frame
- Zero-length lines and dashed outlines are drawn correctly, and hidden layers also hide annotations
- Opens PDFs with Brotli-compressed streams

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
