## 0.1.5

For `flutter_pdfview` 2.11.0.

- Uses much less memory for scans, large drawings and large files, and gives memory back to the system
  while the reader rests
- The engine library is about 15% smaller on 64-bit phones
- The first page starts to draw as soon as the document is open and the view has a size, without waiting
  for the next frame
- Zero-length lines and dashed outlines are drawn correctly, and hidden layers also hide annotations
- Opens PDFs with Brotli-compressed streams

## 0.1.4

- Add an example with horizontal paging and the contents of a document, and a link to the
  [documentation](https://endigo.github.io/flutter_pdfview/platforms/android/)
- No code changes

## 0.1.3

- For `flutter_pdfview` 2.6.0: large documents, faster scans, and form fields and annotations without
  an appearance. See the changelog of `flutter_pdfview`
- Uses version 0.3.0 of the engine library, which the next build downloads

## 0.1.2

- For `flutter_pdfview` 2.3.0: highlights and markers, and the areas of the selected text. See the
  changelog of `flutter_pdfview`
- Uses version 0.2.1 of the engine library, which the next build downloads

## 0.1.1

- For `flutter_pdfview` 2.2.0: two pages side by side, right-to-left and sepia pages, the contents of
  a document, tap positions, and page changes without sliding. See the changelog of `flutter_pdfview`
- Uses version 0.2.0 of the engine library, which the next build downloads

## 0.1.0

Initial release: the Rust engine and Flutter viewer of `flutter_pdfview_rust`, as an opt-in
Android implementation of `flutter_pdfview`.

- Horizontal paging, text search and selection, and password-protected documents on
  Android 7.0 and later
- Opens `content:` URIs from the system file picker and other apps
- Apps download a checksummed library while they are built, so they do not need Rust
