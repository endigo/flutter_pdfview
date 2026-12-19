import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:url_launcher/url_launcher.dart';

import '../engine/engine.dart';
import '../engine/engine_factory.dart';

/// What a viewer needs from outside, so that tests can replace it.
class ViewerServices {
  /// Creates a set of services; the defaults are the real ones.
  const ViewerServices({
    this.createEngine = createPdfEngine,
    this.decodePixels = _decodePixels,
    this.openUrl = _openUrl,
  });

  /// Creates the PDF engine. May throw a [PdfEngineException].
  final PdfEngine Function() createEngine;

  /// Turns premultiplied RGBA pixels into an image.
  final Future<ui.Image> Function(Uint8List pixels, int width, int height) decodePixels;

  /// Opens a link outside the app and returns whether that worked.
  final Future<bool> Function(Uri url) openUrl;

  static Future<ui.Image> _decodePixels(Uint8List pixels, int width, int height) {
    final Completer<ui.Image> image = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, image.complete);
    return image.future;
  }

  static Future<bool> _openUrl(Uri url) => launchUrl(url);
}
