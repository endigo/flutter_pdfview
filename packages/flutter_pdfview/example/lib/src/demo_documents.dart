import 'package:material_ui/material_ui.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

/// A document the showcase can open, with what it demonstrates.
class DemoDocument {
  const DemoDocument({
    required this.title,
    required this.description,
    required this.asset,
    required this.icon,
    this.searchHint,
    this.password,
  });

  final String title;
  final String description;

  /// Asset key, as listed in pubspec.yaml.
  final String asset;
  final IconData icon;

  /// A word worth searching for, to prefill the search field.
  final String? searchHint;

  /// The password that opens it, shown as a hint in the unlock dialog.
  final String? password;

  PdfSource get source => PdfSource.asset(asset);
}

/// Every document bundled with the showcase.
abstract final class DemoDocuments {
  static const DemoDocument guide = DemoDocument(
    title: 'Reading guide',
    description: 'A multi-page document: page slider, go to page, zoom and themes.',
    asset: 'assets/demo.pdf',
    icon: Icons.menu_book_outlined,
  );

  static const DemoDocument links = DemoDocument(
    title: 'Document with links',
    description: 'Tap a link: open it, or handle it yourself.',
    asset: 'assets/demo-link.pdf',
    icon: Icons.link,
  );

  static const DemoDocument outline = DemoDocument(
    title: 'Document with contents',
    description: 'Open the contents and jump to a chapter.',
    asset: 'assets/demo-outline.pdf',
    icon: Icons.toc,
  );

  static const DemoDocument landscape = DemoDocument(
    title: 'Landscape pages',
    description: 'Wide pages: compare fit to width, height and both.',
    asset: 'assets/demo-landscape.pdf',
    icon: Icons.crop_landscape,
  );

  static const DemoDocument searchable = DemoDocument(
    title: 'Searchable text',
    description: 'Find in document, select text, and block copying.',
    asset: 'assets/demo-text.pdf',
    icon: Icons.manage_search,
    searchHint: 'searchable',
  );

  static const DemoDocument protected = DemoDocument(
    title: 'Password-protected',
    description: 'Prompt for the password, retry a wrong one, unlock in place.',
    asset: 'assets/demo-protected.pdf',
    icon: Icons.lock_outline,
    password: 'hunter2',
  );

  static const DemoDocument fonts = DemoDocument(
    title: 'Text without its font',
    description: 'Chinese, Hindi and Thai in a PDF that has no fonts for them.',
    asset: 'assets/demo-fonts.pdf',
    icon: Icons.translate,
  );

  static const DemoDocument corrupted = DemoDocument(
    title: 'Broken file',
    description: 'What a document that cannot open looks like: onError, not a blank view.',
    asset: 'assets/corrupted.pdf',
    icon: Icons.broken_image_outlined,
  );

  /// A small, stable PDF served over HTTPS.
  static const String remoteUrl =
      'https://www.w3.org/WAI/ER/tests/xhtml/testfiles/resources/pdf/dummy.pdf';
}
