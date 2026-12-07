import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

void main() {
  group('Error Handling Tests', () {
    test('PDFView handles missing file path and pdf data', () {
      expect(() => PDFView(filePath: null, pdfData: null), throwsAssertionError);
    });
  });

  group('Zoom validation', () {
    test('rejects invalid maxZoom/minZoom', () {
      expect(() => PDFView(filePath: 'test.pdf', maxZoom: 0), throwsAssertionError);
      expect(() => PDFView(filePath: 'test.pdf', minZoom: 2, maxZoom: 1), throwsAssertionError);
    });
  });

  group('thumbnailRatio validation', () {
    test('rejects out-of-range thumbnailRatio', () {
      expect(() => PDFView(filePath: 'test.pdf', thumbnailRatio: 0), throwsAssertionError);
      expect(() => PDFView(filePath: 'test.pdf', thumbnailRatio: -0.5), throwsAssertionError);
      expect(() => PDFView(filePath: 'test.pdf', thumbnailRatio: 1.5), throwsAssertionError);
    });

    test('accepts thumbnailRatio within (0, 1]', () {
      expect(PDFView(filePath: 'test.pdf', thumbnailRatio: 0.5).thumbnailRatio, 0.5);
      expect(PDFView(filePath: 'test.pdf', thumbnailRatio: 1.0).thumbnailRatio, 1.0);
    });
  });
}
