part of 'visits.dart';

const _limit = 5 << 20;
String _mime(String file) {
  final n = file.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.png')) return 'image/png';
  return 'image/jpeg';
}

class _Upload {
  _Upload(this.bytes, this.initial, this.ext) : name = initial;
  final Uint8List bytes;
  final String initial, ext;
  String name;
  String get fullName {
    final base = name.trim().isEmpty ? initial : name.trim();
    return base.toLowerCase().endsWith(ext) ? base : '$base$ext';
  }

  Json json() => {
    'name': fullName,
    'data': 'data:${_mime(fullName)};base64,${base64Encode(bytes)}',
  };
}

String _reportError(List<_Upload> files) {
  final names = <String>{};
  for (final file in files) {
    final x = file.fullName.toLowerCase();
    if (x == file.ext ||
        x.runes.length > 160 ||
        RegExp(r'[\\/:*?"<>|\p{Cc}\p{Cf}]', unicode: true).hasMatch(x)) {
      return 'Enter a report name without special filename characters.';
    }
    if (!names.add(x)) return 'Give each report a different name.';
  }
  return '';
}

class _Report {
  _Report(this.name, this.day, {this.path, this.data});
  final String name, day;
  final String? path;
  final Uint8List? data;
  bool get pdf => _mime(name) == 'application/pdf';
  Future<Uint8List> read() async => data ?? await api.bytes(path!);
}

List<_Report> _reports(Json patient, List<Json> visits) => [
  for (final v in visits)
    for (final a in rows(v['attachments']))
      _Report(
        a['name'],
        v['visitedOn'],
        path:
            'patients/${patient['id']}/visits/${v['id']}/attachments/${a['id']}',
      ),
];

class ReportGallery extends StatefulWidget {
  const ReportGallery({super.key, required this.patient, required this.visits});
  final Json patient;
  final List<Json> visits;
  @override
  State<ReportGallery> createState() => _ReportGalleryState();
}

class _ReportGalleryState extends State<ReportGallery> {
  bool grid = false;
  // Limit thumbnail loading to the explicitly requested page of reports.
  int start = 0;
  @override
  Widget build(BuildContext context) {
    final files = _reports(widget.patient, widget.visits);
    final offset = start >= files.length ? 0 : start;
    final end = math.min(offset + 6, files.length);
    return panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Reports · ${files.length}', style: _title)),
              if (files.isNotEmpty) ...[
                IconButton(
                  tooltip: 'List view',
                  isSelected: !grid,
                  style: IconButton.styleFrom(
                    backgroundColor: !grid ? mint : null,
                  ),
                  onPressed: () => setState(() => grid = false),
                  icon: const Icon(Icons.view_list_outlined, color: green),
                ),
                IconButton(
                  tooltip: 'Grid view',
                  isSelected: grid,
                  style: IconButton.styleFrom(
                    backgroundColor: grid ? mint : null,
                  ),
                  onPressed: () => setState(() => grid = true),
                  icon: const Icon(Icons.grid_view_outlined, color: green),
                ),
              ],
            ],
          ),
          if (files.isEmpty)
            emptyState(
              Icons.folder_open,
              'No saved reports',
              'Capture a page or upload files when recording a visit.',
            )
          else if (grid) ...[
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) => Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (int i = offset; i < end; i++)
                    InkWell(
                      onTap: () => _preview(context, files, i),
                      child: SizedBox(
                        width: (box.maxWidth - 10) / 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Thumb(
                              key: ValueKey(files[i].path),
                              file: files[i],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              files[i].name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: _label,
                            ),
                            Text(_info(files[i]), style: _small),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (files.length > 6)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: 'Previous reports',
                    onPressed: offset == 0
                        ? null
                        : () => setState(() => start = offset - 6),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${offset + 1}–$end of ${files.length}'),
                  IconButton(
                    tooltip: 'Next reports',
                    onPressed: end >= files.length
                        ? null
                        : () => setState(() => start = end),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
          ] else
            for (int i = 0; i < files.length; i++) ...[
              const Divider(height: 1),
              InkWell(
                onTap: () => _preview(context, files, i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      _fileIcon(files[i].pdf),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(files[i].name, style: _label),
                            Text(_info(files[i]), style: _small),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 18, color: green),
                    ],
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }

  String _info(_Report f) =>
      '${date(f.day)} · ${f.name.split('.').last.toUpperCase()}';
}

Widget _fileIcon(bool pdf) => Container(
  width: 40,
  height: 44,
  decoration: BoxDecoration(
    color: pdf ? const Color(0xfffcf0ed) : mint,
    borderRadius: BorderRadius.circular(8),
  ),
  child: Icon(
    pdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
    color: pdf ? _red : green,
  ),
);

class _Thumb extends StatefulWidget {
  const _Thumb({super.key, required this.file});
  final _Report file;
  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late final Future<Uint8List>? data = widget.file.pdf
      ? null
      : widget.file.read();
  @override
  Widget build(BuildContext context) => Container(
    height: 120,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: widget.file.pdf ? const Color(0xfffcf0ed) : paper,
      borderRadius: BorderRadius.circular(8),
    ),
    child: data == null
        ? Center(child: _fileIcon(true))
        : FutureBuilder<Uint8List>(
            future: data,
            builder: (context, snap) {
              if (snap.hasError)
                return const Center(child: Text('No preview', style: _small));
              if (!snap.hasData)
                return const Center(
                  child: Icon(Icons.image_outlined, color: green),
                );
              return _ImagePreview(bytes: snap.data!, thumb: true);
            },
          ),
  );
}

// Keep clinical photos out of the shared Flutter ImageCache.
class _ImagePreview extends StatefulWidget {
  const _ImagePreview({required this.bytes, this.thumb = false});
  final Uint8List bytes;
  final bool thumb;
  @override
  State<_ImagePreview> createState() => _ImagePreviewState();
}

class _ImagePreviewState extends State<_ImagePreview> {
  ui.Image? _image;
  bool _failed = false;
  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(widget.bytes),
        getTargetSize: (w, h) {
          final scale = math.min(
            1.0,
            (widget.thumb ? 360 : 3200) / math.max(w, h),
          );
          return ui.TargetImageSize(
            width: math.max(1, (w * scale).round()),
            height: math.max(1, (h * scale).round()),
          );
        },
      );
      try {
        final picture = (await codec.getNextFrame()).image;
        if (mounted) {
          setState(() => _image = picture);
        } else {
          picture.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _failed
      ? Center(
          child: widget.thumb
              ? const Icon(Icons.broken_image_outlined)
              : const Text(
                  'Preview unavailable',
                  style: TextStyle(color: Colors.white),
                ),
        )
      : RawImage(image: _image, fit: BoxFit.contain);
}

void _preview(BuildContext context, List<_Report> reports, int index) {
  Navigator.push(
    context,
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _ReportViewer(reports, index),
    ),
  );
}

class _ReportViewer extends StatefulWidget {
  const _ReportViewer(this.reports, this.initial);
  final List<_Report> reports;
  final int initial;
  @override
  State<_ReportViewer> createState() => _ReportViewerState();
}

class _ReportViewerState extends State<_ReportViewer> {
  late int at = widget.initial;
  int page = 0, count = 1, request = 0;
  Uint8List? source, image;
  String error = '';
  bool saving = false;
  _Report get file => widget.reports[at];
  @override
  void initState() {
    super.initState();
    _open(at);
  }

  Future<void> _open(int next, {int? pdfPage}) async {
    final seq = ++request;
    bool active() => mounted && seq == request;
    setState(() {
      at = next;
      page = pdfPage ?? 0;
      image = null;
      error = '';
      if (pdfPage == null) {
        source = null;
        count = 1;
      }
    });
    try {
      final b = source ?? await file.read();
      if (!active()) return;
      source = b;
      if (file.pdf && pdfPage == null) {
        final n = await Native.pdfCount(b);
        if (!active()) return;
        count = n;
      }
      final bytes = file.pdf ? await Native.pdfPage(b, page) : b;
      if (active()) setState(() => image = bytes);
    } catch (_) {
      if (active())
        setState(
          () => error = source == null
              ? 'Could not open this report.'
              : 'Preview unavailable. Download the original to open it.',
        );
    }
  }

  Future<void> _download() async {
    setState(() => saving = true);
    try {
      await Native.save(source!, file.name, _mime(file.name));
    } catch (_) {
      if (mounted) toast('Could not save this report.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.reports.length;
    final tools = Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (count > 1) ...[
          IconButton(
            tooltip: 'Previous page',
            onPressed: page == 0 ? null : () => _open(at, pdfPage: page - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          Text('Page ${page + 1} of $count', style: _label),
          IconButton(
            tooltip: 'Next page',
            onPressed: page >= count - 1
                ? null
                : () => _open(at, pdfPage: page + 1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
        TextButton.icon(
          onPressed: source != null && !saving ? _download : null,
          icon: const Icon(Icons.download_outlined, size: 19),
          label: const Text('Download'),
        ),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            _heading(
              n == 1 ? 'Report preview' : 'Report ${at + 1} of $n',
              () => Navigator.pop(context),
            ),
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous report',
                  onPressed: at == 0 ? null : () => _open(at - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _label,
                      ),
                      if (file.day.isNotEmpty)
                        Text(date(file.day), style: _small),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Next report',
                  onPressed: at + 1 >= n ? null : () => _open(at + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Expanded(
              child: image == null
                  ? Center(
                      child: error.isEmpty
                          ? const CircularProgressIndicator()
                          : SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  errorBox(error),
                                  OutlinedButton(
                                    onPressed: () => _open(at),
                                    child: const Text('Try again'),
                                  ),
                                ],
                              ),
                            ),
                    )
                  : _Zoom(
                      key: ValueKey((
                        request,
                        MediaQuery.orientationOf(context),
                      )),
                      extra: tools,
                      child: _ImagePreview(bytes: image!),
                    ),
            ),
            if (image == null) tools,
          ],
        ),
      ),
    );
  }
}

class _Zoom extends StatefulWidget {
  const _Zoom({super.key, required this.child, this.extra});
  final Widget child;
  final Widget? extra;
  @override
  State<_Zoom> createState() => _ZoomState();
}

class _ZoomState extends State<_Zoom> {
  final transform = TransformationController();
  double scale = 1;
  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  void reset(double value) {
    final bounds = (context.findRenderObject() as RenderBox).size;
    final x = bounds.width * (1 - value) / 2,
        y = math.max(0, bounds.height - 48) * (1 - value) / 2;
    transform.value = Matrix4.diagonal3Values(value, value, 1)
      ..setTranslationRaw(x, y, 0);
    setState(() => scale = value);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: ColoredBox(
          color: const Color(0xff183331),
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            transformationController: transform,
            onInteractionUpdate: (_) =>
                setState(() => scale = transform.value.getMaxScaleOnAxis()),
            child: SizedBox.expand(child: widget.child),
          ),
        ),
      ),
      ColoredBox(
        color: Colors.white,
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceEvenly,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Zoom out',
                    onPressed: scale <= 1
                        ? null
                        : () => reset(math.max(1, scale - .5)),
                    icon: const Icon(Icons.zoom_out, color: green),
                  ),
                  TextButton(
                    onPressed: () => reset(1),
                    child: Text('${(scale * 100).round()}%'),
                  ),
                  IconButton(
                    tooltip: 'Zoom in',
                    onPressed: scale >= 4
                        ? null
                        : () => reset(math.min(4, scale + .5)),
                    icon: const Icon(Icons.zoom_in, color: green),
                  ),
                ],
              ),
              ?widget.extra,
            ],
          ),
        ),
      ),
    ],
  );
}
