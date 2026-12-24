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
