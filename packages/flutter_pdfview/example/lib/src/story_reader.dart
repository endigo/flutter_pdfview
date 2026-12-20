part of 'showcase_screen.dart';

/// A short picture book. Flutter owns the gesture so the same page turn works
/// on vertical-only native viewers and in right-to-left layouts.
class StoryReader extends StatefulWidget {
  const StoryReader({super.key, required this.rtl});
  final bool rtl;

  @override
  State<StoryReader> createState() => _StoryReaderState();
}

class _StoryReaderState extends State<StoryReader> with SingleTickerProviderStateMixin {
  final PageController _pager = PageController();
  late final AnimationController _clock =
      AnimationController(
        vsync: this,
        duration: const Duration(seconds: 6),
        animationBehavior: AnimationBehavior.preserve,
      )..addStatusListener((AnimationStatus status) {
        if (status == AnimationStatus.completed) _turn(_index + 1, playing: true);
      });
  late final AppLifecycleListener _lifecycle;
  int _index = 0;
  bool _playing = false;
  bool _focus = false;
  bool get _rtl => widget.rtl;
  bool get _last => _index == Coast.pages - 1;
  bool get _reduce => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _pause);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _clock.dispose();
    _pager.dispose();
    super.dispose();
  }

  void _pause() {
    if (!_playing) return;
    _clock.stop();
    setState(() => _playing = false);
  }

  void _play() {
    if (_playing) return _pause();
    setState(() => _playing = true);
    if (_last) {
      _turn(0, playing: true);
    } else {
      _clock.forward();
    }
  }

  Future<void> _turn(int page, {bool playing = false}) async {
    if (!playing) _pause();
    if (_reduce || (_index - page).abs() > 1) {
      _pager.jumpToPage(page);
    } else {
      await _pager.animateToPage(
        page,
        duration: const Duration(milliseconds: 460),
        curve: Curves.easeInOutCubic,
      );
    }
    if (!mounted || !_playing) return;
    if (_last) {
      _pause();
    } else {
      _clock.forward(from: 0);
    }
  }

  Future<void> _picker() async {
    _pause();
    final int? selected = await choosePage(context, _index, rtl: _rtl);
    if (selected != null && mounted) await _turn(selected);
  }

  static const List<Color> backdrop = <Color>[
    Color(0xff193844),
    Color(0xff11364d),
    Color(0xff11433f),
    Color(0xff4a263c),
    Color(0xff101c35),
  ];
  @override
  Widget build(BuildContext context) {
    final Duration duration = Duration(milliseconds: _reduce ? 0 : 300);
    return Directionality(
      textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        body: AnimatedContainer(
          color: backdrop[_index],
          duration: duration,
          child: SafeArea(
            child: IconTheme(
              data: const IconThemeData(color: Colors.white),
              child: Column(
                children: <Widget>[
                  _bar(-1, duration, _titleBar()),
                  Expanded(child: _book()),
                  _bar(1, duration, _navigation()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar() => Row(
    children: <Widget>[
      IconButton(
        tooltip: _rtl ? 'رجوع' : 'Back',
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.maybePop(context),
      ),
      Expanded(
        child: Text(
          _rtl ? 'يوم على الساحل' : 'A day on the coast',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      IconButton(
        tooltip: _rtl ? 'عرض الكود' : 'How it works',
        icon: const Icon(Icons.code),
        onPressed: () {
          _pause();
          showRecipe(context, _rtl ? ReaderShowcase.rtl : ReaderShowcase.motion);
        },
      ),
    ],
  );

  Widget _book() => Semantics(
    label: _rtl ? 'الصفحة ${_index + 1} من ${Coast.pages}' : 'Page ${_index + 1} of ${Coast.pages}',
    hint: _rtl ? 'اضغط لإظهار الأدوات أو إخفائها' : 'Tap to toggle controls',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _focus = !_focus),
      child: NotificationListener<ScrollStartNotification>(
        onNotification: (ScrollStartNotification event) {
          if (event.dragDetails != null) _pause();
          return false;
        },
        child: PageView.builder(
          controller: _pager,
          itemCount: Coast.pages,
          onPageChanged: (int index) {
            _clock.reset();
            setState(() => _index = index);
          },
          itemBuilder: (BuildContext context, int index) => AnimatedBuilder(
            animation: _pager,
            builder: (BuildContext context, Widget? child) {
              final double distance = ((_pager.page ?? 0) - index).abs().clamp(0, 1);
              return Transform.scale(scale: _reduce ? 1 : 1 - .10 * distance, child: child);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Center(
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: _StoryPage(index: index, rtl: _rtl),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _navigation() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
    child: Column(
      children: <Widget>[
        _progress(),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            IconButton(
              tooltip: _rtl ? 'اختر الصفحة' : 'Choose a page',
              icon: const Icon(Icons.grid_view),
              onPressed: _picker,
            ),
            IconButton(
              tooltip: _rtl ? 'الصفحة السابقة' : 'Previous page',
              disabledColor: Colors.white30,
              icon: const Icon(Icons.chevron_left),
              onPressed: _index == 0 ? null : () => _turn(_index - 1),
            ),
            if (_rtl)
              Text('${_index + 1} من ${Coast.pages}', style: const TextStyle(color: Colors.white))
            else
              IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: backdrop[_index],
                ),
                tooltip: _playing
                    ? 'Pause'
                    : _last
                    ? 'Replay'
                    : 'Play',
                icon: Icon(
                  _playing
                      ? Icons.pause
                      : _last
                      ? Icons.replay
                      : Icons.play_arrow,
                ),
                onPressed: _play,
              ),
            IconButton(
              tooltip: _rtl ? 'الصفحة التالية' : 'Next page',
              disabledColor: Colors.white30,
              icon: const Icon(Icons.chevron_right),
              onPressed: _last ? null : () => _turn(_index + 1),
            ),
            IconButton(
              tooltip: _rtl ? 'إخفاء الأدوات' : 'Hide controls',
              icon: const Icon(Icons.fullscreen),
              onPressed: () => setState(() => _focus = true),
            ),
          ],
        ),
      ],
    ),
  );

  double _progressFor(int index) {
    if (index < _index) return 1;
    if (index > _index) return 0;
    return _playing || _clock.value > 0 ? _clock.value : 1;
  }

  Widget _progress() => AnimatedBuilder(
    animation: _clock,
    builder: (BuildContext context, Widget? child) => Row(
      children: <Widget>[
        for (int i = 0; i < Coast.pages; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: LinearProgressIndicator(
                value: _progressFor(i),
                backgroundColor: Colors.white24,
                color: Colors.white,
                minHeight: 3,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _bar(double direction, Duration duration, Widget child) {
    return IgnorePointer(
      ignoring: _focus,
      child: ExcludeSemantics(
        excluding: _focus,
        child: AnimatedSlide(
          offset: Offset(0, _focus ? direction : 0),
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(opacity: _focus ? 0 : 1, duration: duration, child: child),
        ),
      ),
    );
  }
}

class _StoryPage extends StatefulWidget {
  const _StoryPage({super.key, required this.index, required this.rtl});
  final int index;
  final bool rtl;

  @override
  State<_StoryPage> createState() => _StoryPageState();
}

class _StoryPageState extends State<_StoryPage> {
  bool _ready = false;
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          PDFView(
            source: widget.rtl ? Coast.arabic : Coast.english,
            defaultPage: widget.index,
            enableSwipe: false,
            autoSpacing: false,
            fitPolicy: FitPolicy.BOTH,
            colorMode: PdfColorMode.light,
            onRender: (_) => setState(() => _ready = true),
            onError: (_) => setState(() => _failed = true),
          ),
          if (_failed)
            ColoredBox(
              color: Colors.white,
              child: Center(
                child: Text(
                  widget.rtl ? 'تعذّر فتح الصفحة' : 'Could not open page',
                  style: const TextStyle(color: Colors.black),
                ),
              ),
            )
          else if (!_ready)
            Image.asset(Coast.preview(widget.index, rtl: widget.rtl), fit: BoxFit.cover),
        ],
      ),
    );
  }
}
