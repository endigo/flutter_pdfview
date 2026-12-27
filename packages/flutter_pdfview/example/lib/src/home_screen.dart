import 'dart:convert';

import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'annotate_screen.dart';
import 'demo_documents.dart';
import 'form_screen.dart';
import 'page_text_screen.dart';
import 'pages_screen.dart';
import 'playground_screen.dart';
import 'reader_screen.dart';
import 'showcase_screen.dart';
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

  Future<void> _read(BuildContext context, DemoDocument document) async {
    final SharedPreferences store = await SharedPreferences.getInstance();
    if (!context.mounted) return;
    final String key = 'reader.${document.asset}';
    final Object? saved = store.get(key);
    PdfReadingState? initial;
    if (saved is String) {
      try {
        final Object? data = jsonDecode(saved);
        if (data is Map<String, Object?>) initial = PdfReadingState.fromMap(data);
      } on FormatException {
        // An unreadable preference should never keep the reader from opening.
      }
    }
    _push(
      context,
      ReaderScreen(
        initial: initial,
        onChanged: (PdfReadingState state) async {
          await store.setString(key, jsonEncode(state.toMap()));
        },
        title: document.title,
        source: document.source,
        searchHint: document.searchHint,
        passwordHint: document.password,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
          const SectionHeader('Reader examples'),
          for (final ReaderShowcase demo in ReaderShowcase.values)
            _ReaderPreview(
              demo: demo,
              onTap: () => _push(context, ShowcaseScreen(demo: demo)),
            ),
          const SectionHeader('Basics'),
          FeatureTile(
            icon: Icons.chrome_reader_mode_outlined,
            title: 'Reader',
            subtitle: 'Page slider, contents, zoom, and one or two pages in light, dark or sepia',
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
            DemoDocuments.outline,
            DemoDocuments.landscape,
            DemoDocuments.fonts,
            DemoDocuments.corrupted,
          ])
            FeatureTile(
              icon: document.icon,
              title: document.title,
              subtitle: document.description,
              onTap: () => _read(context, document),
            ),
          FeatureTile(
            icon: Icons.border_color_outlined,
            title: 'Highlights and markers',
            subtitle: 'Highlight selected text, mark a place, and tap a mark to remove it',
            onTap: () => _push(context, const AnnotateScreen()),
          ),
          FeatureTile(
            icon: Icons.text_snippet_outlined,
            title: 'Text of a page',
            subtitle: 'Read what a page says, and tap a word to mark it',
            onTap: () => _push(context, const PageTextScreen(document: DemoDocuments.searchable)),
          ),
          FeatureTile(
            icon: Icons.edit_note_outlined,
            title: 'Form on a page',
            subtitle:
                'A text field and a button on the page, and your own action for selected text',
            onTap: () => _push(context, const FormScreen()),
          ),
          FeatureTile(
            icon: Icons.grid_view_outlined,
            title: 'Page grid',
            subtitle: 'Every page as a thumbnail, drawn without a viewer. Tap one to read it',
            onTap: () => _push(context, const PagesScreen(document: DemoDocuments.guide)),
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

class _ReaderPreview extends StatelessWidget {
  const _ReaderPreview({required this.demo, required this.onTap});

  final ReaderShowcase demo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: InkWell(
        onTap: onTap,
        child: Row(
          children: <Widget>[
            Ink.image(
              image: AssetImage(demo.cover),
              width: 114,
              height: 108,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(demo.title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      demo.description,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Padding(padding: EdgeInsets.only(right: 10), child: Icon(Icons.chevron_right)),
          ],
        ),
      ),
    );
  }
}
