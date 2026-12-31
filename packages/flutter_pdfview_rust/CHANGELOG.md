## Unreleased

- After a double tap, the page that the zoom leads to is drawn at once instead of after the animation
- Text whose font is not in the PDF keeps its style when the font that replaces it lacks a letter. Only that
  letter comes from another font, which does not always match in weight. Such documents also open faster
- Text of a font that is not in the PDF shows the right letters more often when the PDF only has glyph
  numbers, and nothing instead of wrong letters when they are not known
- Opens documents that need a password only for their attachments
- Pages with an empty crop box show their content, and a form that draws itself no longer makes the page fail

## 0.1.12

For `flutter_pdfview` 2.11.0.

- Uses much less memory. On an older Android phone a page of large drawings takes 174 instead of 357 MB
  and a 100 MB file 191 instead of 325 MB, both including the app itself
- **Android**: memory that a document no longer needs goes back to the system while the reader rests and
  after the document closes
- **iOS**: decoded scans are kept in memory that the system can take back
- **Web**: the browser no longer keeps extra copies of a document and of finished page images
- The first page starts to draw as soon as the document is open and the view has a size, without waiting
  for the next frame
- Zero-length lines and dashed outlines are drawn correctly, and hidden layers also hide annotations
- Opens PDFs with Brotli-compressed streams, up to 256 MiB per stream
- Uses version 0.6.0 of the engine library, which the next build downloads. It is about 15% smaller on
  64-bit Android, 14% on iPhones and 13% on the web

## 0.1.11

For `flutter_pdfview` 2.10.0.

- Fonts that the app supplies with `PdfFonts.register` are used for text that neither the PDF nor the
  system has a font for
- Pages of a document show while it is still downloading, for `PdfSource.network` with `progressive`
- Hindi and Thai in form fields and notes are shaped correctly
- **Android**: Hindi in form fields and notes finds the font of Android 12 and later
- **iOS**: Chinese text whose font is not in the PDF shows all of its characters
- Pages draw in up to a quarter less time (22 to 25% on an iPhone 15 Pro, 5 to 13% on an older Android
  phone), and the next page is prepared while the reader rests, so turning to it is almost instant. A
  slow page shows a preview first
- Low memory on the device frees prepared pages and decoded pictures
- Uses version 0.5.0 of the engine library, which the next build downloads. It is about 9% smaller on
  64-bit Android and 8% on macOS

## 0.1.10

For `flutter_pdfview` 2.9.0.

- Page text with the place of every character, places in the view and on pages, your own actions for
  selected text, and Flutter widgets on pages
- Right-to-left text that is stored from left to right, bold text that is drawn twice, wide and narrow
  spacing, ligatures and text outside the page are read correctly by search, copy and selection
- Faster vector drawings, long pages of text, pages with many pictures and scans in strips, with less
  memory
- Uses version 0.4.0 of the engine library, which the next build downloads. It is about 13% smaller on
  64-bit Android and 5% on macOS

## 0.1.9

- Add an example that searches a document, and a link to the
  [documentation](https://endigo.github.io/flutter_pdfview/platforms/web-desktop/)
- No code changes

## 0.1.8

For `flutter_pdfview` 2.7.0.

- **iOS**: `flutter_pdfview_ios_rust` can use this engine and viewer, with the fonts of iOS for text
  whose font is not in the PDF
- Turning `enableCopy` off also stops a copy that still waits for the text of a long selection
- Uses version 0.3.1 of the engine library, which the next build downloads. On other platforms it
  works like 0.3.0

## 0.1.7

For `flutter_pdfview` 2.6.0.

- **Large documents**: a large local file stays on disk instead of being read into memory.
  Documents can be up to 1 GiB, or 512 MiB on 32-bit Android and the web (it was 256 MiB). Android and
  Linux read a file of 128 MiB or more in place: see the README for what happens when it changes
- **`onError`** also reports a file that changed or can no longer be read while it is open, and
  `reload()` then opens it again
- **Speed**: on Android, zooming into a scan is several times faster, and opening a scan or jumping to a
  page takes about half the time. Two pages can be drawn at the same time
- **Form fields and annotations without an appearance** are drawn: text fields, lists, check boxes,
  highlights, notes, ink, shapes and stamps
- **Text without an embedded font** uses the system's fonts, also for Chinese, Japanese, Korean,
  Cyrillic and Greek. The web has no system fonts
- A search stops after 100,000 matches
- On the web, an image that does not fit in memory no longer closes the other documents, and an
  outdated `pdf_worker.js` from the browser's cache is reported instead of drawing wrong colors
- Uses version 0.3.0 of the engine library, which the next build downloads

## 0.1.6

Draw pages without a viewer, for `PdfDocument` and `PdfPageThumbnail` in flutter_pdfview 2.5.0. The
engine library is the same.

## 0.1.5

- **Web fix**: PDFs did not open on the web, because 0.1.3 and 0.1.4 were published without the
  WebAssembly engine

## 0.1.4

- `onTap`, `onPageTap` and `onAnnotationTap` no longer wait 300 ms for a second tap where a
  double tap does nothing: for mouse clicks away from text, and for touches with
  `enableDoubleTap: false`. Quick taps there are now each reported
- A tap that stops a scroll is no longer reported when another follows quickly elsewhere

## 0.1.3

Report available page layouts to `PDFViewController.getCapabilities()` in flutter_pdfview 2.4.0.

## 0.1.2

For `flutter_pdfview` 2.3.0.

- Draw the app's highlights and markers (`annotations`), and tell where the selected text is
  (`getSelectedTextAreas`)
- **Windows on Arm**: the engine library is built for arm64 too, so apps for Windows on Arm need no Rust
- Uses version 0.2.1 of the engine library, which the next build downloads. The engine is the same; the release adds the arm64 library

## 0.1.1

For `flutter_pdfview` 2.2.0.

- Two pages side by side (`pageMode`), right-to-left pages (`rtl`), sepia pages, and page
  changes without sliding (`animatePageChanges`)
- `getOutline` reads the contents of a document, `onPageTap` reports where a page was tapped, and
  `enableDoubleTap: false` turns off double-tap zoom
- Uses version 0.2.0 of the engine library, which the next build downloads

## 0.1.0

Initial release: `flutter_pdfview` on the web, macOS, Windows and Linux.

- Pages are drawn by [hayro](https://github.com/LaurenzV/hayro), a PDF renderer
  written in Rust: on background isolates on the desktop, in a Web Worker on the web
- A viewer written in Flutter, with the options, callbacks and controller methods of
  `PDFView`
- Search, text selection and copying, links, and password-protected documents
- Text is selected with the mouse and a right-click menu, or by touch with a long press,
  handles and a menu
- Desktop apps download a checksummed library while they are built, so they do not
  need Rust
