part of 'showcase_screen.dart';

/// The part of the screen that a vertical fold or hinge takes up, if any.
Rect? verticalFold(BuildContext context) {
  final Size size = MediaQuery.sizeOf(context);
  for (final DisplayFeature feature in MediaQuery.displayFeaturesOf(context)) {
    final Rect bounds = feature.bounds;
    // A camera cutout is a display feature too, but does not split the screen.
    if (bounds.left > 0 && bounds.right < size.width && bounds.height >= size.height) {
      return bounds;
    }
  }
  return null;
}

/// The pages next to each other on each screen, such as [[0], [1, 2], [3, 4]].
List<List<int>> spreadsOf({required bool twoPages, bool coverAlone = true}) {
  final List<List<int>> spreads = <List<int>>[];
  for (int page = 0; page < Coast.pages; page += spreads.last.length) {
    final bool pair = twoPages && page + 1 < Coast.pages && !(coverAlone && page == 0);
    spreads.add(<int>[page, if (pair) page + 1]);
  }
  return spreads;
}

/// A book that shows two pages side by side where there is room for them: on
/// tablets, unfolded phones and wide windows. Elsewhere it shows one.
class SpreadReader extends StatefulWidget {
  const SpreadReader({super.key});

  @override
  State<SpreadReader> createState() => _SpreadReaderState();
}

class _SpreadReaderState extends State<SpreadReader> {
  PageController _pager = PageController();

  List<List<int>> _spreads = const <List<int>>[];
  int _index = 0;

  /// The page to stay at when the device is folded or turned.
  int _page = 0;
  bool _twoPages = false;
  bool _coverAlone = true;

  Rect? _fold;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fold = verticalFold(context);
    final bool wide = MediaQuery.sizeOf(context).width >= 600;
    _arrange(twoPages: _fold != null || wide, coverAlone: _coverAlone);
  }

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _arrange({required bool twoPages, required bool coverAlone}) {
    if (_spreads.isNotEmpty && twoPages == _twoPages && coverAlone == _coverAlone) return;
    _twoPages = twoPages;
    _coverAlone = coverAlone;
    _spreads = spreadsOf(twoPages: twoPages, coverAlone: coverAlone);
    _index = _spreads.indexWhere((List<int> spread) => spread.contains(_page));
    // The new PageView starts at the same page. The old one still uses its
    // controller until this frame is built.
    final PageController old = _pager;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _pager = PageController(initialPage: _index);
  }

  void _turn(int index) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pager.jumpToPage(index);
    } else {
      _pager.animateToPage(
        index,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  String get _label {
    final List<int> pages = _spreads[_index];
    return pages.length == 1
        ? 'Page ${pages.first + 1} of ${Coast.pages}'
        : 'Pages ${pages.first + 1}–${pages.last + 1} of ${Coast.pages}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      appBar: AppBar(
        title: const Text('Two-page reader'),
        actions: <Widget>[
          if (_twoPages)
            IconButton(
              tooltip: _coverAlone ? 'Pair the cover with page 2' : 'Show the cover on its own',
              isSelected: _coverAlone,
              icon: const Icon(Icons.auto_stories_outlined),
              selectedIcon: const Icon(Icons.auto_stories),
              onPressed: () =>
                  setState(() => _arrange(twoPages: _twoPages, coverAlone: !_coverAlone)),
            ),
          IconButton(
            tooltip: 'How it works',
            icon: const Icon(Icons.code),
            onPressed: () => showRecipe(context, ReaderShowcase.spread),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Semantics(
              label: _label,
              child: PageView.builder(
                key: ValueKey<PageController>(_pager),
                controller: _pager,
                itemCount: _spreads.length,
                onPageChanged: (int index) => setState(() {
                  _index = index;
                  _page = _spreads[index].first;
                }),
                itemBuilder: (BuildContext context, int index) =>
                    _twoPages ? _spread(_spreads[index]) : _single(_spreads[index].single),
              ),
            ),
          ),
          // Centered under the page, or under the middle of the two.
          SafeArea(top: false, left: !_twoPages, right: !_twoPages, child: _navigation()),
        ],
      ),
    );
  }

  Widget _single(int page) => SafeArea(
    top: false,
    bottom: false,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Center(child: _paper(page)),
    ),
  );

  /// Two pages with a small space between them, or on either side of a hinge.
  Widget _spread(List<int> pages) {
    final double width = MediaQuery.sizeOf(context).width;
    final Rect middle = _fold ?? Rect.fromLTWH(width / 2, 0, 0, 0);
    final Rect fold = Rect.fromCenter(
      center: middle.center,
      width: max(middle.width, 12),
      height: middle.height,
    );
    // As in a printed book, the cover is on the right and a last single page
    // on the left.
    final int? left = pages.length == 2 || pages.first > 0 ? pages.first : null;
    final int? right = pages.length == 2 || pages.first == 0 ? pages.last : null;
    final EdgeInsets inset = MediaQuery.paddingOf(context);
    // The narrower side sets the size, so both pages are the same.
    final double room = min(fold.left - inset.left, width - fold.right - inset.right) - 16;
    Widget side(int? page, Alignment alignment) => Align(
      alignment: alignment,
      child: page == null
          ? null
          : ConstrainedBox(
              constraints: BoxConstraints(maxWidth: room),
              child: _paper(page),
            ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: <Widget>[
          SizedBox(width: fold.left, child: side(left, Alignment.centerRight)),
          SizedBox(width: fold.width),
          Expanded(child: side(right, Alignment.centerLeft)),
        ],
      ),
    );
  }

  Widget _paper(int page) => AspectRatio(
    aspectRatio: 2 / 3,
    // A new view for each orientation: on iOS, one that grows with the screen
    // can end up slightly zoomed in.
    child: _StoryPage(
      key: ValueKey<(int, Orientation)>((page, MediaQuery.orientationOf(context))),
      index: page,
      rtl: false,
    ),
  );

  Widget _navigation() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        IconButton(
          tooltip: 'Previous',
          icon: const Icon(Icons.chevron_left),
          onPressed: _index == 0 ? null : () => _turn(_index - 1),
        ),
        SizedBox(width: 150, child: Text(_label, textAlign: TextAlign.center)),
        IconButton(
          tooltip: 'Next',
          icon: const Icon(Icons.chevron_right),
          onPressed: _index == _spreads.length - 1 ? null : () => _turn(_index + 1),
        ),
      ],
    ),
  );
}
