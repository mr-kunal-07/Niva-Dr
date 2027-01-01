part of 'visits.dart';

// Crop bounds are fractions of the rotated, uncropped page. Preview and
// export use the same transform to avoid differences near a page edge.
class _PagePaint extends CustomPainter {
  const _PagePaint(this.image, this.turns, this.crop, this.enhance);
  final ui.Image image;
  final int turns;
  final Rect crop;
  final bool enhance;
  Size get dimensions {
    final w = image.width.toDouble(), h = image.height.toDouble();
    return Size(
      (turns.isEven ? w : h) * crop.width,
      (turns.isEven ? h : w) * crop.height,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / dimensions.width);
    final w = image.width.toDouble(), h = image.height.toDouble();
    canvas.translate(
      (turns.isEven ? w : h) * (.5 - crop.left),
      (turns.isEven ? h : w) * (.5 - crop.top),
    );
    canvas.rotate(turns * math.pi / 2);
    final brush = Paint()..filterQuality = FilterQuality.medium;
    if (enhance) {
      brush.colorFilter = const ColorFilter.matrix([
        .43355,
        .85115,
        .1653,
        0,
        -47.6,
        .43355,
        .85115,
        .1653,
        0,
        -47.6,
        .43355,
        .85115,
        .1653,
        0,
        -47.6,
        0,
        0,
        0,
        1,
        0,
      ]);
    }
    canvas.drawImage(image, Offset(-w / 2, -h / 2), brush);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PagePaint old) =>
      image != old.image ||
      turns != old.turns ||
      enhance != old.enhance ||
      crop != old.crop;

  Future<Uint8List> render(int remaining) async {
    final width = math.max(1, dimensions.width.round()),
        height = math.max(1, dimensions.height.round());
    final rec = ui.PictureRecorder();
    paint(Canvas(rec), dimensions);
    final page = rec.endRecording();
    final picture = await page.toImage(width, height);
    page.dispose();
    try {
      final bytes = await picture.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (bytes == null)
        throw const FormatException('Could not process this report.');
      return await compute(_encodePage, (
        bytes.buffer.asUint8List(),
        width,
        height,
        remaining,
      ));
    } finally {
      picture.dispose();
    }
  }
}

Uint8List _encodePage((Uint8List, int, int, int) args) {
  final (data, w, h, remaining) = args;
  final frame = img.Image.fromBytes(
    width: w,
    height: h,
    bytes: data.buffer,
    numChannels: 4,
  );
  for (final q in [94, 88, 82]) {
    final bytes = img.encodeJpg(frame, quality: q);
    if (bytes.length <= remaining) return bytes;
  }
  throw const FormatException('Scan too large.');
}

const _fullPage = Rect.fromLTWH(0, 0, 1, 1);

class _ScanReview extends StatefulWidget {
  const _ScanReview(this.photo, this.remaining);
  final Uint8List photo;
  final int remaining;
  @override
  State<_ScanReview> createState() => _ScanState();
}

class _ScanState extends State<_ScanReview> {
  ui.Image? _image;
  int _turns = 0;
  bool _enhance = false, _saving = false;
  Rect _crop = _fullPage;
  Rect? _editing;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(widget.photo),
        getTargetSize: (w, h) {
          final scale = math.min(1.0, 2560 / math.max(w, h));
          return ui.TargetImageSize(
            width: math.max(1, (w * scale).round()),
            height: math.max(1, (h * scale).round()),
          );
        },
      );
      try {
        final f = await codec.getNextFrame();
        if (mounted) {
          setState(() => _image = f.image);
        } else {
          f.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'Unable to read this photo. Please retake the page.',
        );
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _accept() async {
    if (_image == null || _saving) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final result = await _PagePaint(
        _image!,
        _turns,
        _crop,
        _enhance,
      ).render(widget.remaining);
      if (mounted) Navigator.pop(context, result);
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error =
              'Unable to fit this scan. Crop further, retake or remove a file.';
        });
    }
  }

  Widget _handle(Size view, bool left, bool top) {
    final frame = _editing!;
    return Positioned(
      left: (left ? frame.left : frame.right) * view.width,
      top: (top ? frame.top : frame.bottom) * view.height,
      child: Semantics(
        label: 'Crop ' + (top ? 'top' : 'bottom') + (left ? ' left' : ' right'),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) {
            final c = _editing!,
                dx = d.delta.dx / view.width,
                dy = d.delta.dy / view.height;
            final gapX = math.min(1.0, math.max(.1, 44 / view.width)),
                gapY = math.min(1.0, math.max(.1, 44 / view.height));
            setState(
              () => _editing = Rect.fromLTRB(
                left
                    ? (c.left + dx).clamp(0.0, math.max(0.0, c.right - gapX))
                    : c.left,
                top
                    ? (c.top + dy).clamp(0.0, math.max(0.0, c.bottom - gapY))
                    : c.top,
                left
                    ? c.right
                    : (c.right + dx).clamp(math.min(1.0, c.left + gapX), 1.0),
                top
                    ? c.bottom
                    : (c.bottom + dy).clamp(math.min(1.0, c.top + gapY), 1.0),
              ),
            );
          },
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: Container(
                width: 21,
                height: 21,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(width: 4, color: brandOrange),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _view() {
    if (_image == null)
      return _error.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : const SizedBox.shrink();
    final painter = _PagePaint(
      _image!,
      _turns,
      _editing == null ? _crop : _fullPage,
      _enhance,
    );
    final picture = AspectRatio(
      aspectRatio: painter.dimensions.aspectRatio,
      child: CustomPaint(painter: painter),
    );
    if (_editing == null) {
      return _Zoom(
        key: ValueKey((_turns, _crop, MediaQuery.orientationOf(context))),
        child: Center(child: picture),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final inside = Size(
          math.max(1, box.maxWidth - 44),
          math.max(1, box.maxHeight - 44),
        );
        final view = applyBoxFit(
          BoxFit.contain,
          painter.dimensions,
          inside,
        ).destination;
        final rect = _editing!;
        return Center(
          child: SizedBox(
            width: view.width + 44,
            height: view.height + 44,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  left: 22,
                  top: 22,
                  right: 22,
                  bottom: 22,
                  child: picture,
                ),
                Positioned.fromRect(
                  rect: Rect.fromLTRB(
                    22 + view.width * rect.left,
                    22 + view.height * rect.top,
                    22 + view.width * rect.right,
                    22 + view.height * rect.bottom,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: brandOrange, width: 2),
                      color: brandOrange.withValues(alpha: .09),
                    ),
                  ),
                ),
                for (final l in [true, false])
                  for (final t in [true, false]) _handle(view, l, t),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tool(
    IconData icon,
    String label,
    VoidCallback tap, {
    bool selected = false,
  }) => Expanded(
    child: TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 5),
        backgroundColor: selected ? accentTint : null,
      ),
      onPressed: _image != null && !_saving ? tap : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 19),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            _heading(
              'Report camera',
              _saving ? null : () => Navigator.pop(context),
            ),
            Expanded(
              child: ColoredBox(
                color: heading,
                child: SizedBox.expand(child: _view()),
              ),
            ),
            if (_error.isNotEmpty) errorBox(_error),
            if (_editing == null)
              Row(
                children: [
                  _tool(
                    Icons.crop,
                    'Crop',
                    () => setState(() => _editing = _crop),
                  ),
                  _tool(
                    Icons.rotate_right,
                    'Rotate',
                    () => setState(() {
                      _turns = (_turns + 1) % 4;
                      _crop = Rect.fromLTRB(
                        1 - _crop.bottom,
                        _crop.left,
                        1 - _crop.top,
                        _crop.right,
                      );
                    }),
                  ),
                  _tool(
                    Icons.document_scanner_outlined,
                    'Enhance',
                    () => setState(() => _enhance = !_enhance),
                    selected: _enhance,
                  ),
                  _tool(
                    Icons.restart_alt,
                    'Original',
                    () => setState(() {
                      _turns = 0;
                      _crop = _fullPage;
                      _enhance = false;
                      _error = '';
                    }),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: _editing != null
                    ? [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setState(() => _editing = null),
                            child: const Text('Cancel crop'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => setState(() {
                              _crop = _editing!;
                              _editing = null;
                            }),
                            child: const Text('Done'),
                          ),
                        ),
                      ]
                    : [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _saving
                                ? null
                                : () => Navigator.pop(context, Uint8List(0)),
                            icon: const Icon(Icons.replay, size: 18),
                            label: const Text('Retake'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _saving || _image == null
                                ? null
                                : _accept,
                            icon: const Icon(Icons.check, size: 18),
                            label: Text(_saving ? 'Saving…' : 'Use photo'),
                          ),
                        ),
                      ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
