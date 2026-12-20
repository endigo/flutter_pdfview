import 'dart:math' show cos, max, min, pi, sin;
import 'dart:ui' as ui;
import 'dart:ui' show DisplayFeature;

import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:material_ui/material_ui.dart';

import 'widgets.dart';

part 'controls_reader.dart';
part 'flip_reader.dart';
part 'spread_reader.dart';
part 'story_reader.dart';

enum ReaderShowcase {
  motion(
    'Animated reader',
    'Play a picture book or swipe at your own pace.',
    'assets/coast/en0.png',
  ),
  controls(
    'Custom controls',
    'Preview pages, zoom in and save your place.',
    'assets/coast/en1.png',
  ),
  spread(
    'Two-page reader',
    'See two pages at once on tablets and unfolded phones.',
    'assets/coast/en2.png',
  ),
  flip(
    'Page flip reader',
    'Drag or tap to turn the pages like a printed book.',
    'assets/coast/en3.png',
  ),
  rtl('RTL reader', 'Swipe right to read the story in Arabic.', 'assets/coast/ar4.png');

  const ReaderShowcase(this.title, this.description, this.cover);
  final String title;
  final String description;
  final String cover;
}

class ShowcaseScreen extends StatelessWidget {
  const ShowcaseScreen({super.key, required this.demo});
  final ReaderShowcase demo;

  @override
  Widget build(BuildContext context) => switch (demo) {
    ReaderShowcase.controls => const ControlsReader(),
    ReaderShowcase.spread => const SpreadReader(),
    ReaderShowcase.flip => const FlipReader(),
    _ => StoryReader(rtl: demo == ReaderShowcase.rtl),
  };
}

// These two editions have the same five illustrations and page dimensions.
// The small previews are exported alongside the PDFs by scripts/make_story.py.
abstract final class Coast {
  static const PdfSource english = PdfSource.asset('assets/coast.pdf');
  static const PdfSource arabic = PdfSource.asset('assets/demo-rtl.pdf');
  static const int pages = 5;

  static String preview(int index, {bool rtl = false}) =>
      'assets/coast/${rtl ? 'ar' : 'en'}$index.png';
}

Future<int?> choosePage(
  BuildContext context,
  int current, {
  bool rtl = false,
  Set<int> bookmarks = const <int>{},
}) {
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (BuildContext context) {
      final ThemeData theme = Theme.of(context);
      return Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(rtl ? 'اختر الصفحة' : 'Choose a page', style: theme.textTheme.titleLarge),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints size) {
                    final int columns = size.maxWidth > 560 ? 5 : 3;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: <Widget>[
                        for (int i = 0; i < Coast.pages; i++)
                          SizedBox(
                            width: (size.maxWidth - (columns - 1) * 12) / columns,
                            child: _thumbnail(context, i, current, rtl, bookmarks),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Widget _thumbnail(BuildContext context, int i, int current, bool rtl, Set<int> bookmarks) =>
    Semantics(
      button: true,
      selected: i == current,
      label: rtl
          ? 'الصفحة ${i + 1}'
          : 'Page ${i + 1}${bookmarks.contains(i) ? ', bookmarked' : ''}',
      excludeSemantics: true,
      onTap: () => Navigator.pop(context, i),
      child: InkWell(
        onTap: () => Navigator.pop(context, i),
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                border: Border.all(
                  width: 2,
                  color: i == current ? Theme.of(context).colorScheme.primary : Colors.transparent,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: Image.asset(Coast.preview(i, rtl: rtl)),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (bookmarks.contains(i))
                  Icon(Icons.bookmark, size: 16, color: Theme.of(context).colorScheme.primary),
                Text('${i + 1}'),
              ],
            ),
          ],
        ),
      ),
    );

Future<void> showRecipe(BuildContext context, ReaderShowcase demo) {
  final (String text, String code) = _recipe(demo);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (BuildContext context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(demo.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(text),
            const SizedBox(height: 16),
            CodeBlock(code),
          ],
        ),
      ),
    ),
  );
}

(String, String) _recipe(ReaderShowcase demo) {
  final bool rtl = demo == ReaderShowcase.rtl;
  return switch (demo) {
    ReaderShowcase.controls => (
      'Drag to preview a page. Release to move the native reader. Bookmarks last until you leave this screen. The previews ship with this example.',
      '''Slider(
  value: preview ?? page.toDouble(),
  max: (pages - 1).toDouble(),
  divisions: pages - 1,
  onChanged: (value) => setState(() => preview = value),
  onChangeEnd: (value) {
    setState(() => preview = null);
    controller.setPage(value.round());
  },
)''',
    ),
    ReaderShowcase.spread => (
      'Each page is its own PDF view, so two fit next to each other when the window is at least 600 wide or a fold splits the screen. '
          'The pages stay clear of a hinge, and folding or turning the device keeps your place. '
          'For long documents or pinch zoom, use the single view in Custom controls.',
      '''const pageCount = 5;
final width = MediaQuery.sizeOf(context).width;
final twoPages = width >= 600;

// The cover on its own, then pairs: 0, 1-2, 3-4.
PageView.builder(
  itemCount: twoPages ? pageCount ~/ 2 + 1 : pageCount,
  itemBuilder: (context, index) {
    final first = twoPages && index > 0 ? index * 2 - 1 : index;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 12,
      children: [
        for (final page in [first, if (twoPages && index > 0) first + 1])
          if (page < pageCount)
            Flexible(
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: IgnorePointer(
                  child: PDFView(
                    key: ValueKey(page),
                    source: const PdfSource.asset('assets/coast.pdf'),
                    defaultPage: page,
                    fitPolicy: FitPolicy.BOTH,
                    enableSwipe: false,
                    autoSpacing: false,
                  ),
                ),
              ),
            ),
      ],
    );
  },
)

// spread_reader.dart also keeps your place when the width
// changes, and avoids the hinge on foldables with
// MediaQuery.displayFeaturesOf(context).''',
    ),
    ReaderShowcase.flip => (
      'A PDF view cannot bend, so pictures of the pages are drawn while a page turns, and the PDF views come back when it lands. '
          'The pictures ship with this example. This snippet turns a flat page; flip_reader.dart bends it, follows your finger and turns two-page spreads.',
      '''// turn is an AnimationController from 0 to 1.
AnimatedBuilder(
  animation: turn,
  builder: (context, _) {
    if (turn.isDismissed) return pdfPage(index);
    if (turn.isCompleted) return pdfPage(index + 1);
    return Stack(
      fit: StackFit.expand,
      children: [
        picture(index + 1),
        Transform(
          alignment: Alignment.centerLeft,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.001)
            ..rotateY(turn.value * pi),
          child: turn.value < 0.5
              ? picture(index)
              : const ColoredBox(color: Colors.white),
        ),
      ],
    );
  },
)

Widget pdfPage(int page) => PDFView(
  key: ValueKey(page),
  source: const PdfSource.asset('assets/coast.pdf'),
  defaultPage: page,
  fitPolicy: FitPolicy.BOTH,
  enableSwipe: false,
  autoSpacing: false,
);

Widget picture(int page) =>
    Image.asset('assets/coast/en\$page.png', fit: BoxFit.cover);''',
    ),
    ReaderShowcase.motion || ReaderShowcase.rtl => (
      'Flutter handles horizontal swipes and builds a native PDF view for each visible page of this short book. '
          '${rtl ? 'RTL layout makes a right swipe advance while PDF indices still increase.' : 'The play button advances every six seconds.'} '
          'For long documents or pinch zoom, use the single view in Custom controls.',
      '''Directionality(
  textDirection: TextDirection.${rtl ? 'rtl' : 'ltr'},
  child: PageView.builder(
    itemCount: 5,
    itemBuilder: (context, index) => Center(
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: IgnorePointer(
          child: PDFView(
            source: const PdfSource.asset('assets/${rtl ? 'demo-rtl' : 'coast'}.pdf'),
            defaultPage: index,
            fitPolicy: FitPolicy.BOTH,
            enableSwipe: false,
            autoSpacing: false,
          ),
        ),
      ),
    ),
  ),
)''',
    ),
  };
}
