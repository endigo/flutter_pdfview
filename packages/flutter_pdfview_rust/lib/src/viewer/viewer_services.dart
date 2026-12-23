import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../engine/engine.dart';
import '../engine/engine_factory.dart';
import 'phone.dart';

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

  static bool _canDefer = isPhone;

  /// iOS takes the GPU from apps in the background. A deferred image that fails
  /// to upload stays blank, while the other way waits. Flutter finishes the
  /// uploads that started before.
  static bool get _deferUpload =>
      _canDefer &&
      (defaultTargetPlatform != TargetPlatform.iOS ||
          SchedulerBinding.instance.lifecycleState == AppLifecycleState.resumed);

  static Future<ui.Image> _decodePixels(Uint8List pixels, int width, int height) {
    if (_deferUpload) {
      try {
        // Request vsync before the synchronous pixel copy. The image will be
        // ready for paint before the UI isolate handles the frame.
        SchedulerBinding.instance.ensureVisualUpdate();
        return Future.value(
          ui.decodeImageFromPixelsSync(pixels, width, height, ui.PixelFormat.rgba8888),
        );
      } on String catch (error) {
        // Flutter throws strings here, also when the device falls back to Skia.
        if (!error.contains('not implemented on Skia')) throw Exception(error);
        _canDefer = false;
      }
    }
    final Completer<ui.Image> image = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, image.complete);
    return image.future;
  }

  static Future<bool> _openUrl(Uri url) => launchUrl(url);
}
