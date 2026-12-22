import 'dart:typed_data';
import 'dart:ui' show Color;

/// Multiplies the opaque RGBA [pixels] with [tint].
void tintPixels(Uint8List pixels, Color tint) {
  final Uint8List red = _multiplied(tint.r);
  final Uint8List green = _multiplied(tint.g);
  final Uint8List blue = _multiplied(tint.b);
  for (int i = 0; i < pixels.length; i += 4) {
    pixels[i] = red[pixels[i]];
    pixels[i + 1] = green[pixels[i + 1]];
    pixels[i + 2] = blue[pixels[i + 2]];
  }
}

Uint8List _multiplied(double factor) =>
    Uint8List.fromList(<int>[for (int value = 0; value < 256; value++) (value * factor).round()]);
