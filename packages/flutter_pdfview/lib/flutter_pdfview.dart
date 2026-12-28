/// A Flutter plugin that shows PDF documents: with PDFKit on iOS, Android's own
/// PDF renderer (`androidx.pdf`) on Android, and a renderer written in Rust on
/// the web, macOS, Windows and Linux.
///
/// Add a [PDFView] to the widget tree with a [PdfSource] (an asset, a file, a
/// URI, bytes or a URL), then drive the document from Dart through the
/// [PDFViewController] handed to [PDFView.onViewCreated]:
///
/// ```dart
/// PDFView(
///   source: PdfSource.asset('assets/manual.pdf'),
///   fitPolicy: FitPolicy.BOTH,
///   pageAlignment: PageAlignment.top, // optional; default centers short docs
///   onViewCreated: (PDFViewController controller) async {
///     final int? pages = await controller.getPageCount();
///     await controller.setPage(0);
///     // Not every device has a text layer — always check first.
///     if (await controller.isTextLayerSupported()) {
///       await controller.searchText('invoice');
///     }
///   },
/// )
/// ```
///
/// To draw pages or read their text without a viewer, open a [PdfDocument], or show page previews
/// with [PdfPageThumbnail].
///
/// Importing `package:flutter_pdfview/flutter_pdfview.dart` exposes the entire
/// public API of the plugin; the libraries under `src/` are implementation
/// details and must not be imported directly.
///
/// The viewers are reached through
/// `package:flutter_pdfview_platform_interface`. Apps do not need to depend on
/// it — only alternative platform implementations do.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:material_ui/material_ui.dart'
    show Theme, Slider, PopupMenuButton, PopupMenuEntry, PopupMenuItem, Icons;

import 'src/download/download.dart';
import 'src/download/folder.dart';

// The public value types live in the platform interface so that every
// implementation shares them, but they stay part of this package's public API.
export 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show
        AnnotationTapCallback,
        DrawCallback,
        ErrorCallback,
        FitPolicy,
        LinkHandlerCallback,
        LoadCompleteCallback,
        PDFPasswordFailure,
        PageAlignment,
        PageChangedCallback,
        PageErrorCallback,
        PageTapCallback,
        PasswordRequiredCallback,
        PdfAnnotation,
        PdfColorMode,
        PdfDocumentError,
        PdfDocumentException,
        PdfFont,
        PdfFonts,
        PdfHighlight,
        PdfMarker,
        PdfOutlineEntry,
        PdfPageMode,
        PdfPagePosition,
        PdfTextPage,
        PdfPageWidget,
        PdfPageWidgetsBuilder,
        PdfScript,
        PdfSelection,
        PdfTextArea,
        PdfTextMatch,
        RenderCallback,
        SearchResultChangedCallback,
        TapCallback,
        TextSelectionChangedCallback;

part 'src/download/cache.dart';
part 'src/pdf_document.dart';
part 'src/pdf_page_thumbnail.dart';
part 'src/pdf_selection_action.dart';
part 'src/pdf_source.dart';
part 'src/pdf_view.dart';
part 'src/pdf_view_controller.dart';
part 'src/pdf_view_settings.dart';
part 'src/types.dart';
part 'src/reader_controls.dart';
part 'src/reading_state.dart';
