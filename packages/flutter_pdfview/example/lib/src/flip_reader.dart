part of 'showcase_screen.dart';

/// A book whose pages turn like paper. A PDF view cannot bend, so the turning
/// page is drawn from pictures and the PDF pages come back when it lands.
class FlipReader extends StatefulWidget {
  const FlipReader({super.key});

  @override
  State<FlipReader> createState() => _FlipReaderState();
}

class _FlipReaderState extends State<FlipReader> with SingleTickerProviderStateMixin {
  /// Where the book is open: 1 is the second spread, and 1.5 is halfway
  /// through the turn to the third.
  late final AnimationController _position = AnimationController.unbounded(vsync: this)
    ..addListener(_land);
  List<List<int>> _spreads = const <List<int>>[];
  bool _twoPages = false;

  /// The spread that the last turn goes to, and the one the PDF views show.
  int _target = 0;
  int _open = 0;

  /// The spreads that the current drag can reach.
  double _first = 0;
  double _last = 0;

  final List<ImageInfo?> _pictures = List<ImageInfo?>.filled(Coast.pages, null);
  final List<VoidCallback> _stopLoading = <VoidCallback>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stopLoading.isEmpty) _loadPictures();
    final bool twoPages = verticalFold(context) != null || MediaQuery.sizeOf(context).width >= 600;
    if (_spreads.isNotEmpty && twoPages == _twoPages) return;
    // Stay at the same page when the device is folded or turned.
    final int page = _spreads.isEmpty ? 0 : _spreads[_target].first;
    _twoPages = twoPages;
    _spreads = spreadsOf(twoPages: twoPages);
    _target = _open = _spreads.indexWhere((List<int> spread) => spread.contains(page));
    _position.value = _open.toDouble();
  }

  void _loadPictures() {
    for (int page = 0; page < Coast.pages; page++) {
      final ImageStream stream = AssetImage(
        Coast.preview(page),
      ).resolve(createLocalImageConfiguration(context));
      final ImageStreamListener listener = ImageStreamListener((ImageInfo picture, _) {
        setState(() {
          _pictures[page]?.dispose();
          _pictures[page] = picture;
        });
      });
      stream.addListener(listener);
      _stopLoading.add(() => stream.removeListener(listener));
    }
  }

  @override
  void dispose() {
    for (final VoidCallback stop in _stopLoading) {
      stop();
    }
    for (final ImageInfo? picture in _pictures) {
      picture?.dispose();
    }
    _position.dispose();
    super.dispose();
  }

  /// Brings the PDF views back when a turn has ended.
  void _land() {
    final int spread = _position.value.round();
    if (_position.value == spread && spread != _open) setState(() => _open = spread);
  }

  void _turn(int spread, {Curve curve = Curves.easeInOut}) {
    final int target = spread.clamp(0, _spreads.length - 1);
    setState(() => _target = target);
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target.toDouble();
      return;
    }
    final double distance = (target - _position.value).abs();
    _position.animateTo(
      target.toDouble(),
      duration: Duration(milliseconds: (800 * distance).clamp(150, 1200).round()),
      curve: curve,
    );
  }

  void _dragStart(DragStartDetails details) {
    _position.stop();
    _first = max(0, _position.value.ceil() - 1);
    _last = min(_spreads.length - 1, _position.value.floor() + 1);
  }

  void _dragEnd(double velocity) {
    final double position = _position.value;
    _turn(
      velocity < -300
          ? position.ceil()
          : velocity > 300
          ? position.floor()
          : position.round(),
      curve: Curves.easeOut,
    );
  }

  String get _label {
    final List<int> pages = _spreads[_target];
    return pages.length == 1
        ? 'Page ${pages.first + 1} of ${Coast.pages}'
        : 'Pages ${pages.first + 1}–${pages.last + 1} of ${Coast.pages}';
  }

  /// The page on the left or right side of a spread. The cover is on the right,
  /// and so is the only page of a narrow screen.
  int? _left(int spread) => _twoPages && _spreads[spread].first > 0 ? _spreads[spread].first : null;
  int? _right(int spread) {
    final List<int> pages = _spreads[spread];
    return !_twoPages || pages.length == 2 || pages.first == 0 ? pages.last : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      appBar: AppBar(
        title: const Text('Page flip reader'),
        actions: <Widget>[
          IconButton(
            tooltip: 'How it works',
            icon: const Icon(Icons.code),
            onPressed: () => showRecipe(context, ReaderShowcase.flip),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints size) => _book(size.biggest),
            ),
          ),
          SafeArea(top: false, left: !_twoPages, right: !_twoPages, child: _navigation()),
        ],
      ),
    );
  }

  Widget _book(Size size) {
    final EdgeInsets inset = MediaQuery.paddingOf(context);
    final double middle = _twoPages
        ? verticalFold(context)?.center.dx ?? size.width / 2
        : (size.width + inset.left - inset.right) / 2;
    final double side = min(middle - inset.left, size.width - middle - inset.right) - 16;
    final double height = min(size.height - 48, (_twoPages ? side : side * 2) * 3 / 2);
    final double width = height * 2 / 3;
    // The right page, which is the only one on a narrow screen. Pages turn
    // around its left edge.
    final Rect page = Rect.fromLTWH(
      _twoPages ? middle : middle - width / 2,
      (size.height - height) / 2,
      width,
      height,
    );
    final int? left = _left(_open);
    final int? right = _right(_open);
    return Semantics(
      label: _label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (TapUpDetails tap) =>
            _turn(tap.localPosition.dx < middle ? _target - 1 : _target + 1),
        onHorizontalDragStart: _dragStart,
        onHorizontalDragUpdate: (DragUpdateDetails drag) {
          final double turned = drag.primaryDelta! / (_twoPages ? width * 2 : width);
          _position.value = (_position.value - turned).clamp(_first, _last);
        },
        onHorizontalDragEnd: (DragEndDetails drag) => _dragEnd(drag.primaryVelocity ?? 0),
        child: AnimatedBuilder(
          animation: _position,
          builder: (BuildContext context, Widget? pages) {
            final int spread = _position.value.floor();
            final double turn = _position.value - spread;
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Offstage(offstage: turn > 0, child: pages),
                if (turn > 0)
                  CustomPaint(
                    painter: _TurningPage(
                      turn: turn,
                      page: page,
                      pictures: <ui.Image?>[
                        for (final ImageInfo? picture in _pictures) picture?.image,
                      ],
                      left: _left(spread),
                      front: _right(spread)!,
                      back: _left(spread + 1),
                      right: _right(spread + 1),
                    ),
                  ),
              ],
            );
          },
          child: Stack(
            children: <Widget>[
              if (left != null)
                Positioned.fromRect(rect: page.shift(Offset(-width, 0)), child: _pdf(left)),
              if (right != null) Positioned.fromRect(rect: page, child: _pdf(right)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pdf(int page) => _StoryPage(
    key: ValueKey<(int, Orientation)>((page, MediaQuery.orientationOf(context))),
    index: page,
    rtl: false,
  );

  Widget _navigation() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        IconButton(
          tooltip: 'Previous',
          icon: const Icon(Icons.chevron_left),
          onPressed: _target == 0 ? null : () => _turn(_target - 1),
        ),
        SizedBox(width: 150, child: Text(_label, textAlign: TextAlign.center)),
        IconButton(
          tooltip: 'Next',
          icon: const Icon(Icons.chevron_right),
          onPressed: _target == _spreads.length - 1 ? null : () => _turn(_target + 1),
        ),
      ],
    ),
  );
}

/// Draws one page turning around the left edge of [page], over the pages that
/// lie still on either side.
class _TurningPage extends CustomPainter {
  const _TurningPage({
    required this.turn,
    required this.page,
    required this.pictures,
    required this.left,
    required this.front,
    required this.back,
    required this.right,
  });

  /// From 0, flat on the right, to 1, flat on the left.
  final double turn;
  final Rect page;
  final List<ui.Image?> pictures;

  /// The pages that lie still.
  final int? left;
  final int? right;

  /// The two sides of the turning page. The back is blank on a narrow screen.
  final int front;
  final int? back;

  static const Color _paper = Color(0xfffff9ec);
  static const int _strips = 32;

  /// The slope of the paper at [along], from 0 at the spine to 1 at the edge.
  /// The edge leads the way, which bends the page.
  double _slope(double along) =>
      pi * (turn + 0.3 * sin(pi * turn) * (2 * along - 1)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final Rect facing = page.shift(Offset(-page.width, 0));
    _still(canvas, left, facing);
    _still(canvas, right, page);

    // Follow the paper from the spine to the edge, seen from above the book.
    final double eye = page.width * 8;
    final List<Offset> top = <Offset>[page.topLeft];
    final List<Offset> bottom = <Offset>[page.bottomLeft];
    double across = 0;
    double height = 0;
    for (int i = 0; i < _strips; i++) {
      final double slope = _slope((i + 0.5) / _strips);
      across += cos(slope) * page.width / _strips;
      height += sin(slope) * page.width / _strips;
      final double closer = eye / (eye - height);
      final double x = page.left + across * closer;
      top.add(Offset(x, page.center.dy - page.height / 2 * closer));
      bottom.add(Offset(x, page.center.dy + page.height / 2 * closer));
    }

    canvas.save();
    canvas.clipRect(left == null ? page : page.expandToInclude(facing));
    canvas.drawRect(
      Rect.fromPoints(page.topLeft, Offset(top.last.dx, page.bottom)).inflate(10),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35 * sin(pi * turn))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    canvas.restore();

    // Each strip is higher than the one before it, so this order is right
    // where the page curls over itself.
    for (int i = 0; i < _strips; i++) {
      _strip(
        canvas,
        <Offset>[top[i], bottom[i], top[i + 1], bottom[i + 1]],
        i / _strips,
        (i + 1) / _strips,
      );
    }
  }

  void _still(Canvas canvas, int? index, Rect rect) {
    if (index == null) return;
    final ui.Image? picture = pictures[index];
    canvas.drawRect(rect, Paint()..color = _paper);
    if (picture == null) return;
    canvas.drawImageRect(
      picture,
      Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble()),
      rect,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  void _strip(Canvas canvas, List<Offset> corners, double from, double to) {
    final bool showsFront = corners[2].dx > corners[0].dx;
    final int? index = showsFront ? front : back;
    final ui.Image? picture = index == null ? null : pictures[index];
    // Paper is darker where it is steeper.
    Color shade(double along, Color color) =>
        Color.lerp(Colors.black, color, 0.7 + 0.3 * cos(_slope(along)).abs())!;

    if (picture == null) {
      // With no facing page to land on, the page fades out at the end.
      final double alpha = index == null ? ((1 - turn) * 4).clamp(0, 1) : 1;
      final ui.Vertices shape = ui.Vertices(ui.VertexMode.triangleStrip, corners);
      canvas.drawVertices(
        shape,
        BlendMode.src,
        Paint()..color = shade((from + to) / 2, _paper).withValues(alpha: alpha),
      );
      shape.dispose();
      return;
    }
    // The back of the page is mirrored.
    final double start = (showsFront ? from : 1 - from) * picture.width;
    final double end = (showsFront ? to : 1 - to) * picture.width;
    final double height = picture.height.toDouble();
    final ui.Vertices shape = ui.Vertices(
      ui.VertexMode.triangleStrip,
      corners,
      textureCoordinates: <Offset>[
        Offset(start, 0),
        Offset(start, height),
        Offset(end, 0),
        Offset(end, height),
      ],
      colors: <Color>[
        for (final double along in <double>[from, from, to, to]) shade(along, Colors.white),
      ],
    );
    final ui.ImageShader shader = ui.ImageShader(
      picture,
      TileMode.clamp,
      TileMode.clamp,
      Matrix4.identity().storage,
      filterQuality: FilterQuality.medium,
    );
    canvas.drawVertices(shape, BlendMode.modulate, Paint()..shader = shader);
    shape.dispose();
    shader.dispose();
  }

  @override
  bool shouldRepaint(_TurningPage old) => true;
}
