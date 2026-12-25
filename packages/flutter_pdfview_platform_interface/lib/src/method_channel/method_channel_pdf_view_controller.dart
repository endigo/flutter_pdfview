import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../pdf_annotation.dart';
import '../pdf_outline.dart';
import '../pdf_page_text.dart';
import '../pdf_selection.dart';
import '../pdf_view_callbacks.dart';
import '../pdf_view_platform_controller.dart';
import '../types.dart';

/// Drives one native PDF view over its per-view method channel.
///
/// The channel name is `plugins.endigo.io/pdfview_<id>`, where `id` is the
/// platform view id. Both bundled implementations register it.
class MethodChannelPdfViewController
    implements
        PdfViewPlatformController,
        PdfOutlinePlatformController,
        PdfSelectionPlatformController,
        PdfCoordinatesPlatformController,
        PdfLayoutPlatformController,
        PdfZoomPlatformController {
  /// Connects to the view with the given platform view [id] and dispatches its
  /// events to [callbacks].
  MethodChannelPdfViewController(int id, PdfViewCallbacks callbacks)
    : _channel = MethodChannel('plugins.endigo.io/pdfview_$id'),
      _callbacks = callbacks {
    _channel.setMethodCallHandler(_onMethodCall);
  }

  final MethodChannel _channel;

  /// Null once [dispose] has run, which makes in-flight calls no-ops.
  PdfViewCallbacks? _callbacks;

  /// Serializes concurrent [setPosition] calls (and [getPosition] waits) so
  /// platform order matches call order for any number of overlapping callers.
  Future<void> _setPositionQueue = Future<void>.value();

  /// Serializes concurrent [setScale] calls (and [getScale] waits).
  Future<void> _setScaleQueue = Future<void>.value();

  @override
  void updateCallbacks(PdfViewCallbacks callbacks) {
    // Only replace while live; after dispose the controller stays inert.
    if (_callbacks == null) return;
    _callbacks = callbacks;
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    _callbacks = null;
  }

  Future<bool?> _onMethodCall(MethodCall call) async {
    final PdfViewCallbacks? callbacks = _callbacks;
    if (callbacks == null) return null;

    switch (call.method) {
      case 'onRender':
        callbacks.onRender?.call(call.arguments['pages']);
        return null;
      case 'onPageChanged':
        callbacks.onPageChanged?.call(call.arguments['page'], call.arguments['total']);
        return null;
      case 'onError':
        callbacks.onError?.call(call.arguments['error']);
        return null;
      case 'onPageError':
        callbacks.onPageError?.call(call.arguments['page'], call.arguments['error']);
        return null;
      case 'onPasswordRequired':
        callbacks.onPasswordRequired?.call(
          call.arguments['incorrect'] == true
              ? PDFPasswordFailure.incorrect
              : PDFPasswordFailure.missing,
        );
        return null;
      case 'onLinkHandler':
        callbacks.onLinkHandler?.call(call.arguments);
        return null;
      case 'onLoadComplete':
        callbacks.onLoadComplete?.call(call.arguments['pages']);
        return null;
      case 'onDraw':
        callbacks.onDraw?.call(
          (call.arguments['pdfXOffset'] as num).toDouble(),
          (call.arguments['pdfYOffset'] as num).toDouble(),
          (call.arguments['pdfScale'] as num).toDouble(),
        );
        return null;
      case 'onTap':
        callbacks.onTap?.call();
        return null;
      case 'onPageTap':
        callbacks.onPageTap?.call(
          call.arguments['page'] as int,
          Offset((call.arguments['x'] as num).toDouble(), (call.arguments['y'] as num).toDouble()),
        );
        return null;
      case 'onTextSelectionChanged':
        callbacks.onTextSelectionChanged?.call(call.arguments['text'] as String?);
        return null;
      case 'onSearchResultChanged':
        callbacks.onSearchResultChanged?.call(
          (call.arguments['currentIndex'] as num?)?.toInt() ?? -1,
          (call.arguments['total'] as num?)?.toInt() ?? 0,
        );
        return null;
      case 'onSelectionAction':
        callbacks.onSelectionAction?.call(
          call.arguments['index'] as int,
          call.arguments['title'] as String,
          PdfSelection.fromMap(call.arguments),
        );
        return null;
    }
    throw MissingPluginException('${call.method} was invoked but has no handler');
  }

  @override
  Future<int?> getPageCount() async {
    final int? pageCount = await _channel.invokeMethod('pageCount');
    return pageCount;
  }

  @override
  Future<Size> getCurrentPageSize() async {
    final Object? pageSize = await _channel.invokeMethod<Object?>('currentPageSize');
    if (pageSize is List && pageSize.length >= 2) {
      return Size(
        (pageSize[0] as num?)?.toDouble() ?? 0.0,
        (pageSize[1] as num?)?.toDouble() ?? 0.0,
      );
    }
    return Size.zero;
  }

  @override
  Future<Offset> getPosition() async {
    await _setPositionQueue;
    final Object? position = await _channel.invokeMethod<Object?>('getPosition');
    if (position is List && position.length >= 2) {
      return Offset(
        (position[0] as num?)?.toDouble() ?? 0.0,
        (position[1] as num?)?.toDouble() ?? 0.0,
      );
    }
    return Offset.zero;
  }

  @override
  Future<double> getScale() async {
    await _setScaleQueue;
    final Object? scale = await _channel.invokeMethod<Object?>('getScale');
    return (scale as num?)?.toDouble() ?? 1.0;
  }

  /// PDFKit (iOS) has a fitted scale of its own. The other native engines
  /// do not know the method: their fitted page has scale 1.
  @override
  Future<double> getFitScale() async {
    try {
      final Object? scale = await _channel.invokeMethod<Object?>('getFitScale');
      final double? value = (scale as num?)?.toDouble();
      return value != null && value.isFinite && value > 0 ? value : 1.0;
    } on MissingPluginException {
      return 1.0;
    }
  }

  @override
  Future<PdfPagePosition?> viewToPage(Offset offset) async {
    final Object? place = await _convert('viewToPage', <String, Object?>{
      'x': offset.dx,
      'y': offset.dy,
    });
    return switch (place) {
      {'page': final int page, 'x': final num x, 'y': final num y} => PdfPagePosition(
        pageIndex: page,
        position: Offset(x.toDouble(), y.toDouble()),
      ),
      null => null,
      _ => throw FormatException('Not a place on a page', place),
    };
  }

  @override
  Future<Offset?> pageToView(PdfPagePosition position) async {
    final Object? offset = await _convert('pageToView', <String, Object?>{
      'page': position.pageIndex,
      'x': position.position.dx,
      'y': position.position.dy,
    });
    return switch (offset) {
      {'x': final num x, 'y': final num y} => Offset(x.toDouble(), y.toDouble()),
      null => null,
      _ => throw FormatException('Not a place in the viewer', offset),
    };
  }

  Future<Object?> _convert(String method, Map<String, Object?> place) async {
    await _setPositionQueue;
    await _setScaleQueue;
    try {
      return await _channel.invokeMethod<Object?>(method, place);
    } on MissingPluginException {
      throw UnsupportedError('This PDF viewer cannot convert between the view and its pages.');
    }
  }

  @override
  Future<bool> setPosition(Offset position) {
    final Completer<bool> result = Completer<bool>();
    _setPositionQueue = _setPositionQueue.then((_) async {
      try {
        final bool isSet =
            await _channel.invokeMethod<bool>('setPosition', <String, double>{
              'xPos': position.dx,
              'yPos': position.dy,
            }) ??
            false;
        if (!result.isCompleted) {
          result.complete(isSet);
        }
      } catch (error, stackTrace) {
        if (!result.isCompleted) {
          result.completeError(error, stackTrace);
        }
      }
    });
    // Keep the queue alive after a failure so later calls still run.
    _setPositionQueue = _setPositionQueue.catchError((Object _) {});
    return result.future;
  }

  @override
  Future<bool> setScale(double scale) {
    final Completer<bool> result = Completer<bool>();
    _setScaleQueue = _setScaleQueue.then((_) async {
      try {
        final bool isSet =
            await _channel.invokeMethod<bool>('setScale', <String, double>{'scale': scale}) ??
            false;
        if (!result.isCompleted) {
          result.complete(isSet);
        }
      } catch (error, stackTrace) {
        if (!result.isCompleted) {
          result.completeError(error, stackTrace);
        }
      }
    });
    // Keep the queue alive after a failure so later calls still run.
    _setScaleQueue = _setScaleQueue.catchError((Object _) {});
    return result.future;
  }

  @override
  Future<bool> setZoomLimits(double minZoom, double midZoom, double maxZoom) async {
    return await _channel.invokeMethod<bool>('setZoomLimits', <String, dynamic>{
          'minZoom': minZoom,
          'midZoom': midZoom,
          'maxZoom': maxZoom,
        }) ??
        false;
  }

  @override
  Future<String> getScreenshot(String fileName) async {
    final String imageFileName =
        await _channel.invokeMethod<String>('getScreenshot', <String, dynamic>{
          'fileName': fileName,
        }) ??
        '';
    return imageFileName;
  }

  @override
  Future<bool> unlock(String password) async {
    return await _channel.invokeMethod<bool>('unlock', <String, dynamic>{'password': password}) ??
        false;
  }

  @override
  Future<bool> reload() async {
    final bool result = await _channel.invokeMethod<bool>('reload') ?? false;
    return result;
  }

  @override
  Future<int?> getCurrentPage() async {
    final int? currentPage = await _channel.invokeMethod('currentPage');
    return currentPage;
  }

  @override
  Future<bool?> setPage(int page, {bool withAnimation = false}) async {
    final bool? isSet = await _channel.invokeMethod('setPage', <String, dynamic>{
      'page': page,
      'withAnimation': withAnimation,
    });
    return isSet;
  }

  @override
  Future<void> updateSettings(Map<String, dynamic> updates) {
    return _channel.invokeMethod('updateSettings', updates);
  }

  @override
  Future<bool> isTextLayerSupported() async {
    return await _channel.invokeMethod<bool>('isTextLayerSupported') ?? false;
  }

  @override
  Future<List<PdfTextMatch>> searchText(String query, {bool caseSensitive = false}) async {
    final Object? raw = await _invokeTextMethod<Object?>('searchText', <String, dynamic>{
      'query': query,
      'caseSensitive': caseSensitive,
    });
    if (raw is! List) return const <PdfTextMatch>[];
    return raw.whereType<Map<Object?, Object?>>().map(PdfTextMatch.fromMap).toList(growable: false);
  }

  @override
  Future<PdfTextMatch?> nextMatch() => _activateMatch('nextMatch');

  @override
  Future<PdfTextMatch?> previousMatch() => _activateMatch('previousMatch');

  @override
  Future<PdfTextMatch?> setCurrentMatch(int index) =>
      _activateMatch('setCurrentMatch', <String, dynamic>{'index': index});

  @override
  Future<String?> getSelectedText() => _invokeTextMethod<String?>('getSelectedText');

  @override
  Future<List<PdfTextArea>> getSelectedTextAreas() async {
    try {
      return PdfTextArea.listFrom(await _invokeTextMethod<Object?>('getSelectedTextAreas'));
    } on MissingPluginException {
      throw UnsupportedError('This PDF viewer cannot tell where the selected text is.');
    }
  }

  // clearSearch / clearSelection deliberately do not go through
  // _invokeTextMethod: clearing nothing is a truthful outcome on a platform with
  // no text layer, so they stay no-ops rather than throwing.
  @override
  Future<void> clearSearch() async {
    await _channel.invokeMethod<void>('clearSearch');
  }

  @override
  Future<void> clearSelection() async {
    await _channel.invokeMethod<void>('clearSelection');
  }

  Future<PdfTextMatch?> _activateMatch(String method, [Map<String, dynamic>? arguments]) async {
    final Object? raw = await _invokeTextMethod<Object?>(method, arguments);
    return raw is Map<Object?, Object?> ? PdfTextMatch.fromMap(raw) : null;
  }

  @override
  Future<Set<PdfLayoutFeature>> getLayoutFeatures() async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return const <PdfLayoutFeature>{
        PdfLayoutFeature.horizontalPaging,
        PdfLayoutFeature.doublePage,
        PdfLayoutFeature.rtl,
      };
    }
    try {
      final List<String>? names = await _channel.invokeListMethod<String>('getLayoutFeatures');
      return <PdfLayoutFeature>{
        for (final PdfLayoutFeature feature in PdfLayoutFeature.values)
          if (names?.contains(feature.name) ?? false) feature,
      };
    } on MissingPluginException {
      // AndroidX ships together with the plugin and implements this method.
      // The independently published AndroidPdfViewer (PDFium) 1.x predates it.
      return const <PdfLayoutFeature>{PdfLayoutFeature.horizontalPaging};
    }
  }

  /// A native side that does not know the method cannot read outlines.
  @override
  Future<bool> isOutlineSupported() async {
    try {
      return await _channel.invokeMethod<bool>('isOutlineSupported') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<List<PdfOutlineEntry>> getOutline() async {
    try {
      return PdfOutlineEntry.listFrom(await _channel.invokeMethod<Object?>('getOutline'));
    } on MissingPluginException {
      throw UnsupportedError('This PDF viewer cannot read outlines.');
    }
  }

  /// Invokes a text-layer method, turning a platform that has no text layer into
  /// an [UnsupportedError] instead of a value that reads as a real answer.
  Future<T?> _invokeTextMethod<T>(String method, [Map<String, dynamic>? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      if (error.code == kPdfTextLayerUnsupportedCode) {
        throw UnsupportedError(
          error.message ?? 'The text layer is not supported on this platform.',
        );
      }
      rethrow;
    }
  }
}
