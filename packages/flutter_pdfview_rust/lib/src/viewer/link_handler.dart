import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

import '../engine/engine.dart';
import 'page_content.dart';
import 'viewer_options.dart';
import 'viewport_model.dart';
import 'viewport_navigator.dart';

/// Finds and follows the links on pages.
class LinkHandler {
  /// Creates a handler for the links in [content].
  LinkHandler({
    required this.content,
    required this.navigator,
    required this.options,
    required this.openUrl,
    required this.callbacks,
  });

  /// Loads the links.
  final PageContent content;

  /// Follows links inside the document.
  final ViewportNavigator navigator;

  /// The live settings.
  final ViewerOptions options;

  /// Opens a link in the browser.
  final Future<bool> Function(Uri url) openUrl;

  /// Returns the callbacks to report to, or null once nobody listens.
  final PdfViewCallbacks? Function() callbacks;

  /// The link at [at], as far as the links of its page are loaded.
  PdfPageLink? linkAt(PagePoint at) {
    for (final PdfPageLink link in content.linksOf(at.page)?.reversed ?? const <PdfPageLink>[]) {
      if (link.rect.contains(at.point)) return link;
    }
    return null;
  }

  /// Follows the link at [at], if there is one.
  Future<void> followAt(PagePoint at) async {
    // Awaiting only when needed keeps the call inside the user's click, which
    // browsers require for opening a tab.
    if (content.linksOf(at.page) == null) await content.loadLinks(at.page);
    final PdfPageLink? link = linkAt(at);
    if (link != null) follow(link);
  }

  /// Scrolls to an internal target. Opens an http(s) one unless the app
  /// prevents that, and reports every external one, as on iOS.
  void follow(PdfPageLink link) {
    final int? page = link.pageIndex;
    if (page != null) {
      navigator.goToPoint(page, link.target);
      return;
    }
    final String? target = link.uri;
    if (target == null) return;
    final Uri? url = Uri.tryParse(target);
    if (!options.preventLinkNavigation &&
        url != null &&
        (url.isScheme('http') || url.isScheme('https'))) {
      unawaited(_open(url));
    }
    callbacks()?.onLinkHandler?.call(target);
  }

  Future<void> _open(Uri url) async {
    Object? problem;
    try {
      if (!await openUrl(url)) problem = 'no app accepted it';
    } on Exception catch (error) {
      problem = error;
    }
    if (problem != null) debugPrint('flutter_pdfview: could not open $url: $problem');
  }
}
