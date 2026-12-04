import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_documents.dart';
import 'playground_screen.dart';
import 'reader_screen.dart';
import 'sources_screen.dart';
import 'widgets.dart';

/// The showcase's home: every feature, one tap away.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.themeMode, required this.onCycleTheme});

  final ThemeMode themeMode;
  final VoidCallback onCycleTheme;

  IconData get _themeIcon => switch (themeMode) {
    ThemeMode.light => Icons.light_mode,
    ThemeMode.dark => Icons.dark_mode,
    ThemeMode.system => Icons.brightness_auto,
  };

  void _push(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute<void>(builder: (BuildContext context) => screen));
  }

  void _read(BuildContext context, DemoDocument document) {
    _push(
      context,
      ReaderScreen(
        title: document.title,
        source: document.source,
        searchHint: document.searchHint,
        passwordHint: document.password,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('flutter_pdfview'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Theme: ${themeMode.name}',
            icon: Icon(_themeIcon),
            onPressed: onCycleTheme,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          _Hero(theme: theme),
          const SectionHeader('Start here'),
          FeatureTile(
            icon: Icons.chrome_reader_mode_outlined,
            title: 'Reader',
            subtitle: 'Page slider, go to page, zoom, page colors and fit modes',
            onTap: () => _read(context, DemoDocuments.guide),
          ),
          FeatureTile(
            icon: Icons.download_for_offline_outlined,
            title: 'Open from anywhere',
            subtitle: 'Assets, URLs, files, URIs and bytes, with the code for each',
            onTap: () => _push(context, const SourcesScreen()),
          ),
          const SectionHeader('Features'),
          for (final DemoDocument document in <DemoDocument>[
            DemoDocuments.searchable,
            DemoDocuments.protected,
            DemoDocuments.links,
            DemoDocuments.landscape,
            DemoDocuments.corrupted,
          ])
            FeatureTile(
              icon: document.icon,
              title: document.title,
              subtitle: document.description,
              onTap: () => _read(context, document),
            ),
          const SectionHeader('For developers'),
          FeatureTile(
            icon: Icons.tune,
            title: 'Playground',
            subtitle: 'Every option live, the callbacks it fires, and the code to copy',
            onTap: () => _push(context, const PlaygroundScreen()),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.theme});

  final ThemeData theme;

  String get _engine => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 'PDFKit on iOS',
    TargetPlatform.android => "Android's own PDF renderer",
    _ => 'iOS and Android',
  };

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = theme.colorScheme;
    return Card(
      color: colors.primaryContainer,
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(Icons.picture_as_pdf, size: 36, color: colors.onPrimaryContainer),
            const SizedBox(height: 12),
            Text(
              'Native PDF viewing for Flutter',
              style: theme.textTheme.titleLarge?.copyWith(color: colors.onPrimaryContainer),
            ),
            const SizedBox(height: 6),
            Text(
              'Rendered by $_engine: search, selection, passwords and dark pages, '
              'with no PDF engine bundled in your app.',
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.onPrimaryContainer),
            ),
          ],
        ),
      ),
    );
  }
}
