test('import the native package without installing a PDF native module in Jest', () => {
  const {PdfView, renderPage, getPageText} = require('@endigo/react-native-pdfview');
  expect(PdfView).toBeDefined();
  expect(typeof getPageText).toBe('function');
  expect(typeof renderPage).toBe('function');
});
