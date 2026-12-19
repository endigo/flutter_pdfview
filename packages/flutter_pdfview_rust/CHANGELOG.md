## 0.1.0

Initial release: `flutter_pdfview` on the web, macOS, Windows and Linux.

- Pages are drawn by [hayro](https://github.com/LaurenzV/hayro), a PDF renderer
  written in Rust: on background isolates on the desktop, in a Web Worker on the web
- A viewer written in Flutter, with the options, callbacks and controller methods of
  `PDFView`
- Search, text selection and copying, links, and password-protected documents
- Desktop apps download a checksummed library while they are built, so they do not
  need Rust
