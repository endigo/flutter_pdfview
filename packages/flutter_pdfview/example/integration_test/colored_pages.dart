import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:path_provider/path_provider.dart';

/// A document with a page of each of [sizes], in points: red, blue, red, …
Uint8List coloredPages(List<Size> sizes) {
  final StringBuffer pdf = StringBuffer('%PDF-1.4\n');
  final List<int> offsets = <int>[];
  void object(String body) {
    offsets.add(pdf.length);
    pdf.write('${offsets.length} 0 obj\n$body\nendobj\n');
  }

  object('<</Type/Catalog/Pages 2 0 R>>');
  final String kids = <String>[for (int i = 0; i < sizes.length; i++) '${3 + 2 * i} 0 R'].join(' ');
  object('<</Type/Pages/Count ${sizes.length}/Kids[$kids]>>');
  for (int i = 0; i < sizes.length; i++) {
    final String box = '0 0 ${sizes[i].width} ${sizes[i].height}';
    object('<</Type/Page/Parent 2 0 R/MediaBox[$box]/Contents ${4 + 2 * i} 0 R>>');
    final String fill = '${i.isEven ? '1 0 0' : '0 0 1'} rg $box re f';
    object('<</Length ${fill.length}>>stream\n$fill\nendstream');
  }
  final int xref = pdf.length;
  pdf.write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
  for (final int offset in offsets) {
    pdf.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  pdf.write('trailer<</Size ${offsets.length + 1}/Root 1 0 R>>\nstartxref\n$xref\n%%EOF\n');
  return ascii.encode(pdf.toString());
}

/// Where the red and blue pages of [coloredPages] are across the middle of a
/// view of [size], from left to right.
Future<List<({double left, double right})>> pagesShown(
  PDFViewController controller,
  Size size,
) async {
  final Directory directory = await getTemporaryDirectory();
  final String path = await controller.getScreenshot('${directory.path}/pages.png');
  final ui.Codec codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  final ui.Image image = (await codec.getNextFrame()).image;
  final ByteData pixels = (await image.toByteData())!;
  final double scale = image.width / size.width;
  final int row = 4 * image.width * (image.height ~/ 2);
  final List<({double left, double right})> pages = <({double left, double right})>[];
  int start = 0;
  String previous = '';
  for (int x = 0; x <= image.width; x++) {
    String color = '';
    if (x < image.width) {
      final int red = pixels.getUint8(row + 4 * x);
      final int green = pixels.getUint8(row + 4 * x + 1);
      final int blue = pixels.getUint8(row + 4 * x + 2);
      if (green < 100 && (red - blue).abs() > 100) color = red > blue ? 'red' : 'blue';
    }
    if (color == previous) continue;
    if (previous != '') pages.add((left: start / scale, right: x / scale));
    start = x;
    previous = color;
  }
  image.dispose();
  codec.dispose();
  return pages;
}
