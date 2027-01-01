import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

typedef Json = Map<String, dynamic>;
// Use dark foregrounds for both the bright action fill and light surfaces.
const brandOrange = Color(0xfff97316),
    onOrange = Color(0xff15191f),
    accent = Color(0xffb84408),
    accentTint = Color(0xfffff7ed),
    heading = Color(0xff111827),
    ink = Color(0xff1f2937),
    muted = Color(0xff5b6474),
    paper = Color(0xfff9fafb),
    line = Color(0xffe5e7eb),
    stroke = Color(0xffd1d5db),
    layer = Color(0xfff3f4f6),
    danger = Color(0xffb02f29),
    dangerTint = Color(0xfffef1ef),
    success = Color(0xff157148),
    successTint = Color(0xffe6f6ed);
const corners = BorderRadius.all(Radius.circular(8));
const selectionText = TextStyle(fontFamily: 'Inter', fontSize: 14, color: ink);
final destructiveAction = FilledButton.styleFrom(
  backgroundColor: danger,
  foregroundColor: Colors.white,
);
final messenger = GlobalKey<ScaffoldMessengerState>();
final navigator = GlobalKey<NavigatorState>();
final profileChanged = ValueNotifier<int>(0);
const usbOrigin = 'http://127.0.0.1:8787';
const clinicStartupTimeout = Duration(seconds: 90);
Api api = Api();

class ApiError implements Exception {
  final String message;
  final int status;
  ApiError(this.message, [this.status = 0]);
  @override
  String toString() => message;
}

String parseOrigin(String input) {
  final url = Uri.tryParse(input.trim());
  if (url == null ||
      !url.hasAuthority ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment ||
      !['', '/'].contains(url.path) ||
      url.port < 1 ||
      url.port > 65535 ||
      !(url.scheme == 'https' ||
          (url.scheme == 'http' &&
              ['localhost', '127.0.0.1'].contains(url.host)))) {
    throw ApiError('Use an HTTPS clinic address or the local USB connection.');
  }
  return url.origin;
}

class Api {
  Api({String clinicUrl = const String.fromEnvironment('NIVA_CLINIC_URL')})
    : clinicOrigin = _bundledOrigin(clinicUrl);

  static String? _bundledOrigin(String value) {
    if (value.isEmpty) return null;
    try {
      final url = parseOrigin(value);
      return url.startsWith('https://') ? url : null;
    } on ApiError {
      return null;
    }
  }

  final String? clinicOrigin;
  late String origin = clinicOrigin ?? usbOrigin;
  String email = '';

  void restoreAddress(String stored) {
    try {
      origin = parseOrigin(stored);
    } on ApiError {
      origin = clinicOrigin ?? usbOrigin;
    }
  }

  Json profile = {};
  String _cookie = '';
  String? _cookieOrigin;
  bool sessionSaveFailed = false;
  bool get hasSession => _cookie.isNotEmpty && _cookieOrigin == origin;
  static final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
  int _generation = 0;

  // A saved cookie only permits a server check. Never restore an account,
  // profile or patient data from local storage.
  Future<void> restoreSession() async {
    final server = origin;
    final generation = _generation;
    try {
      final token = await Native.readSession(server);
      if (generation != _generation || server != origin) return;
      if (token != null && _tokenPattern.hasMatch(token)) {
        _cookie = 'niva_session=$token';
        _cookieOrigin = server;
      }
    } on ApiError {
      // A missing or invalidated Keystore key must not block manual sign-in.
    }
  }

  Future<void> _acceptLogin(HttpClientResponse response, Uri uri) async {
    final cookies = response.cookies.where((c) => c.name == 'niva_session');
    final cookie = cookies.length == 1 ? cookies.single : null;
    final age = cookie?.maxAge;
    if (cookie == null ||
        !_tokenPattern.hasMatch(cookie.value) ||
        !cookie.httpOnly ||
        cookie.path != '/' ||
        (uri.scheme == 'https' && !cookie.secure) ||
        (age != null && age <= 0)) {
      throw ApiError('Invalid clinic session. Please sign in again.');
    }
    _cookie = 'niva_session=${cookie.value}';
    _cookieOrigin = uri.origin;
    sessionSaveFailed = false;
    if (age == null) return;
    final expires = DateTime.now().add(
      Duration(seconds: age.clamp(1, 8 * 3600)),
    );
    try {
      await Native.writeSession(
        uri.origin,
        cookie.value,
        expires.millisecondsSinceEpoch,
      );
    } on ApiError {
      sessionSaveFailed = true;
    }
  }

  Future<void> clearSession() async {
    final saved = _cookie.isNotEmpty;
    reset();
    if (saved) await Native.clearSession();
  }

  // Remove the saved token before waiting on a potentially sleeping server.
  // Keep the in-memory token only long enough to revoke it remotely.
  Future<void> logout() async {
    bool cleared = _cookie.isEmpty;
    try {
      if (!cleared) {
        try {
          await Native.clearSession();
          cleared = true;
        } on ApiError {
          // A successful server revocation also prevents restoration.
        }
      }
      await post('logout');
    } catch (_) {
      throw ApiError(
        cleared
            ? 'Signed out locally. The clinic server could not be reached.'
            : 'Could not confirm logout. Reconnect and try again before sharing this phone.',
      );
    } finally {
      reset();
    }
  }

  void Function()? onExpired;
  HttpClient _client = _newClient();
  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 18);
  void restartTransport() {
    _generation++;
    _client.close(force: true);
    _client = _newClient();
  }

  void reset() {
    restartTransport();
    profile = {};
    email = '';
    _cookie = '';
    _cookieOrigin = null;
    sessionSaveFailed = false;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Object? data]) =>
      _send('POST', path, body: data ?? {});
  Future<dynamic> put(String path, Object data) =>
      _send('PUT', path, body: data);
  Future<dynamic> patch(String path, Object data) =>
      _send('PATCH', path, body: data);
  Future<dynamic> delete(String path) => _send('DELETE', path);
  Future<Uint8List> bytes(String path) async =>
      await _send('GET', path, binary: true) as Uint8List;
  Future<String> transcribe(Uint8List pcm, String language) async {
    final r = await _send(
      'POST',
      'transcribe?language=$language',
      raw: pcm,
      mime: 'application/octet-stream',
    );
    return r['text'] as String;
  }

  Future<Json> saveProfile(Map<String, String> text, Uint8List? png) async {
    final boundary = 'NivaForm${DateTime.now().microsecondsSinceEpoch}';
    final b = BytesBuilder();
    void add(String s) => b.add(utf8.encode(s));
    for (final e in text.entries) {
      add(
        '--$boundary\r\nContent-Disposition: form-data; name="${e.key}"\r\n\r\n${e.value}\r\n',
      );
    }
    if (png != null) {
      add(
        '--$boundary\r\nContent-Disposition: form-data; name="logo"; filename="logo.png"\r\nContent-Type: image/png\r\n\r\n',
      );
      b.add(png);
      add('\r\n');
    }
    add('--$boundary--\r\n');
    return await _send(
          'PUT',
          'profile',
          raw: b.takeBytes(),
          mime: 'multipart/form-data; boundary=$boundary',
        )
        as Json;
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Uint8List? raw,
    String? mime,
    bool binary = false,
  }) async {
    final generation = _generation;
    try {
      final uri = Uri.parse('$origin/api/$path');
      if (uri.origin != origin || !uri.path.startsWith('/api/'))
        throw ApiError('Invalid clinic route.');
      final req = await _client.openUrl(method, uri);
      if (generation != _generation) {
        req.abort();
        throw ApiError('Session changed.');
      }
      req.followRedirects = false;
      req.headers.set('X-Niva', '1');
      if (hasSession && uri.origin == _cookieOrigin) {
        req.headers.set(HttpHeaders.cookieHeader, _cookie);
      }
      if (raw != null || body != null) {
        final data = raw ?? utf8.encode(jsonEncode(body));
        req.headers.set(
          HttpHeaders.contentTypeHeader,
          mime ?? 'application/json',
        );
        req.contentLength = data.length;
        req.add(data);
      }
      // A suspended hosted server may take a while to answer the first read.
      // Keep normal timeouts for writes and never automatically replay them.
      final starting =
          method == 'GET' &&
          path == 'session' &&
          email.isEmpty &&
          uri.scheme == 'https';
      final response = await req.close().timeout(
        starting
            ? clinicStartupTimeout
            : Duration(
                seconds:
                    path.startsWith('transcribe') ||
                        (method == 'POST' && path == 'consultation-assistant')
                    ? 55
                    : 25,
              ),
      );
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 25))) {
        if (buffer.length + chunk.length > 24 * 1024 * 1024)
          throw ApiError('The response is too large to read safely.');
        buffer.add(chunk);
      }
      if (generation != _generation) throw ApiError('Session changed.');
      final status = response.statusCode;
      if (status == 401 &&
          path != 'login' &&
          (hasSession || email.isNotEmpty)) {
        final notify = email.isNotEmpty;
        try {
          await clearSession();
        } on ApiError {
          // The server has already rejected this token.
        }
        if (notify) onExpired?.call();
      }
      if (status >= 300 && status < 400)
        throw ApiError('Use the final HTTPS address for your clinic.', status);
      if (status < 200 || status >= 300) {
        String msg = 'Clinic request failed ($status).';
        try {
          msg = jsonDecode(utf8.decode(buffer.toBytes()))['error'] as String;
        } catch (_) {}
        throw ApiError(msg, status);
      }
      if (binary) return buffer.takeBytes();
      final decoded = buffer.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(utf8.decode(buffer.takeBytes()));
      if (method == 'POST' && (path == 'login' || path == 'setup')) {
        if (decoded is! Json ||
            decoded['email'] is! String ||
            uri.origin != origin) {
          throw ApiError('Invalid sign-in response.');
        }
        await _acceptLogin(response, uri);
        if (generation != _generation || origin != uri.origin) {
          throw ApiError('Session changed.');
        }
      }
      return decoded;
    } on ApiError {
      rethrow;
    } on HandshakeException {
      throw ApiError('The clinic certificate could not be verified.');
    } on FormatException {
      throw ApiError('This address did not return a valid clinic response.');
    } on TimeoutException {
      throw ApiError('Clinic timed out. Check the record before retrying.');
    } on IOException {
      throw ApiError(
        'Cannot reach the clinic. Check the connection and server address.',
      );
    }
  }
}

class NativeFile {
  final String name, mime;
  final Uint8List bytes;
  const NativeFile({
    required this.name,
    required this.mime,
    required this.bytes,
  });
}

class Native {
  static const _channel = MethodChannel('in.nivaclinic/bridge');
  static Future<T> _call<T>(String method, [Json? args]) async {
    try {
      return await _channel.invokeMethod(method, args) as T;
    } on PlatformException catch (e) {
      throw ApiError(e.message ?? 'Action unavailable on this phone.');
    }
  }

  static Future<String?> readSession(String origin) =>
      _call('readSession', {'origin': origin});
  static Future<void> writeSession(
    String origin,
    String token,
    int expiresAt,
  ) => _call('writeSession', {
    'origin': origin,
    'token': token,
    'expiresAt': expiresAt,
  });
  static Future<void> clearSession() => _call('clearSession');
  static Future<String> address() => _call('address');
  static Future<void> setAddress(String value) =>
      _call('setAddress', {'value': value});
  static Future<void> launch(String url) => _call('external', {'url': url});
  static Future<List<NativeFile>> pick({
    bool camera = false,
    bool reports = false,
  }) async {
    final files = await _call<List>('pick', {
      'camera': camera,
      'reports': reports,
    });
    return files
        .map(
          (e) =>
              NativeFile(name: e['name'], bytes: e['bytes'], mime: e['mime']),
        )
        .toList();
  }

  static Future<Uint8List> resize(
    Uint8List bytes,
    int maxSide, {
    bool png = false,
  }) => _call('resize', {'bytes': bytes, 'side': maxSide, 'png': png});
  static Future<void> save(Uint8List bytes, String name, String mime) =>
      _call('save', {'bytes': bytes, 'name': name, 'mime': mime});
  static Future<int> pdfCount(Uint8List pdf) =>
      _call('pdfCount', {'bytes': pdf});
  static Future<Uint8List> pdfPage(Uint8List pdf, int index) =>
      _call('pdfPage', {'bytes': pdf, 'index': index});
  static Future<Uint8List> makePdf(
    String title,
    List<String> lines, {
    Uint8List? logo,
  }) => _call('makePdf', {'title': title, 'lines': lines, 'logo': logo});
  static Future<void> printPdf(Uint8List pdf, String title) =>
      _call('printPdf', {'bytes': pdf, 'title': title});
  static Future<void> sharePrescription(Uint8List pdf) =>
      _call('sharePrescription', {'bytes': pdf, 'reviewed': true});
  static Future<void> startRecording() => _call('start');
  static Future<Uint8List> stopRecording() => _call('stop');
  static Future<void> cancelRecording() => _call('cancel');
  static Future<double> amplitude() => _call('amplitude');

  static Future<bool> dictationMode([bool? live]) =>
      _call('dictationMode', live == null ? null : {'live': live});

  // Only one recognizer owns the phone microphone. Match events to its
  // session even if an old service callback arrives in a different visit.
  static int? _liveId;
  static Future<bool> startLive(
    int id,
    String locale,
    void Function(String type, String text, Uint8List? pcm) event, {
    bool conversation = false,
  }) async {
    _liveId = id;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (call.method == 'liveSpeech' &&
          args is Map &&
          args['id'] == id &&
          _liveId == id &&
          args['type'] is String) {
        final pcm = args['pcm'];
        event(
          args['type'],
          args['text'] is String ? args['text'] : '',
          pcm is Uint8List ? pcm : null,
        );
      }
    });
    try {
      return await _call<bool>('liveStart', {
        'id': id,
        'language': locale,
        if (conversation) 'conversation': true,
      });
    } on MissingPluginException {
      return false;
    }
  }

  static void detachLive(int id) {
    if (_liveId != id) return;
    _liveId = null;
    _channel.setMethodCallHandler(null);
  }

  static Future<Uint8List?> stopLive(int id) => _call('liveStop', {'id': id});
  static Future<void> cancelLive(int id) => _call('liveCancel', {'id': id});
}

List<Json> rows(dynamic items) => (items as List? ?? []).cast<Json>();
String patientID(dynamic number) => 'NV-${number.toString().padLeft(4, "0")}';
DateTime istNow() =>
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
String today([int offset = 0]) =>
    istNow().add(Duration(days: offset)).toIso8601String().substring(0, 10);
String date(dynamic iso, [bool withTime = false]) {
  if (iso == null || iso == '') return '—';
  final s = iso.toString();
  var d = DateTime.tryParse(s);
  if (d == null) return '—';
  if (s.length > 10 && d.isUtc)
    d = d.add(const Duration(hours: 5, minutes: 30));
  return DateFormat(
    withTime ? 'dd/MM/yyyy, h:mm a' : 'dd/MM/yyyy',
    'en_US',
  ).format(d);
}

int age(String dob) {
  final d = DateTime.tryParse(dob);
  if (d == null) return 0;
  final n = istNow();
  return n.year -
      d.year -
      ((n.month < d.month || n.month == d.month && n.day < d.day) ? 1 : 0);
}

String money(num amount) => NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: amount % 1 == 0 ? 0 : 2,
).format(amount);
void toast(String message) {
  messenger.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
}

Future<void> external(String url) async {
  try {
    await Native.launch(url);
  } catch (e) {
    toast('$e');
  }
}

Future<dynamic> go(BuildContext context, String path, {bool replace = false}) {
  if (replace) return Navigator.of(context).pushReplacementNamed(path);
  return Navigator.of(context).pushNamed(path);
}

Widget panel({required Widget child, EdgeInsetsGeometry? padding}) => Container(
  width: double.infinity,
  padding: padding ?? const EdgeInsets.all(12),
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: corners,
    border: Border.all(color: line),
  ),
  child: child,
);
// Shared, flat tabs for time ranges, patient sections and follow-ups.
Widget clinicTabs(
  List<String> labels,
  int selected,
  ValueChanged<int> change, {
  Widget Function(int index)? badge,
  bool compact = false,
}) => Material(
  color: Colors.white,
  shape: const RoundedRectangleBorder(
    borderRadius: corners,
    side: BorderSide(color: line),
  ),
  clipBehavior: Clip.antiAlias,
  child: Row(
    children: [
      for (final (index, label) in labels.indexed)
        Expanded(
          flex: compact && label.length > 4 ? 5 : 4,
          child: Semantics(
            button: true,
            selected: index == selected,
            child: Ink(
              decoration: BoxDecoration(
                color: index == selected ? accentTint : Colors.white,
                border: Border(
                  bottom: BorderSide(
                    color: index == selected ? brandOrange : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: InkWell(
                onTap: () => change(index),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            color: index == selected ? accent : muted,
                            fontSize: compact ? 12 : 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (badge != null) badge(index),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  ),
);

Widget fieldLabel(String label) => Text(
  label,
  style: const TextStyle(fontSize: 13, color: ink, fontWeight: FontWeight.w600),
);
Widget emptyState(
  IconData icon,
  String title,
  String message, {
  Widget? action,
}) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        padding: const EdgeInsets.all(11),
        decoration: const BoxDecoration(
          color: accentTint,
          borderRadius: corners,
        ),
        child: Icon(icon, color: accent, size: 26),
      ),
      const SizedBox(height: 10),
      Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: heading,
        ),
      ),
      const SizedBox(height: 5),
      Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(color: muted),
      ),
      if (action != null)
        Padding(padding: const EdgeInsets.only(top: 12), child: action),
    ],
  ),
);
Widget errorBox(String message) => message.isEmpty
    ? const SizedBox.shrink()
    : Container(
        padding: const EdgeInsets.all(11),
        decoration: const BoxDecoration(
          color: dangerTint,
          borderRadius: corners,
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: danger, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(message, style: const TextStyle(color: danger)),
            ),
          ],
        ),
      );
Widget avatar(Json patient, {double size = 38}) => _Photo(
  key: ValueKey(
    '${patient['id']}${patient['updatedAt']}${patient['hasPhoto']}',
  ),
  p: patient,
  size: size,
);

class _Photo extends StatefulWidget {
  final Json p;
  final double size;
  const _Photo({super.key, required this.p, required this.size});
  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  late final photo = widget.p['hasPhoto'] == true
      ? api.bytes('patients/${widget.p['id']}/photo')
      : null;
  @override
  Widget build(BuildContext context) {
    final name = (widget.p['name'] ?? widget.p['patientName'] ?? '')
        .toString()
        .trim();
    final initials = name
        .split(RegExp(r'\s+'))
        .take(2)
        .map((w) => w.isEmpty ? '' : w.characters.first)
        .join()
        .toUpperCase();
    final index = (widget.p['number'] ?? 0) as int;
    final label = Center(
      child: Text(
        initials,
        style: TextStyle(
          color: const [
            accent,
            Color(0xff4c4691),
            Color(0xff2363a5),
            Color(0xff915726),
          ][index % 4],
          fontSize: widget.size * .36,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: corners,
      child: Container(
        width: widget.size,
        height: widget.size,
        color: const [
          accentTint,
          Color(0xffedebff),
          Color(0xffe2efff),
          Color(0xffffefdc),
        ][index % 4],
        child: FutureBuilder<Uint8List>(
          future: photo,
          builder: (context, s) => s.hasData
              ? Image.memory(
                  s.data!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => label,
                )
              : label,
        ),
      ),
    );
  }
}

Future<T?> sheet<T>(BuildContext context, String title, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 5),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: heading,
                          fontSize: 17,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(width: double.infinity, child: child),
                ),
              ),
            ],
          ),
        ),
      ),
    );
Future<bool> confirm(
  BuildContext context,
  String title,
  String message, {
  String action = 'Confirm',
  bool danger = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: danger ? destructiveAction : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
Widget dateField(
  String label,
  String value,
  ValueChanged<String> onChanged, {
  String? min,
  String? max,
  bool clearable = false,
}) => _DateField(label, value, onChanged, min, max, clearable);

class _DateField extends StatefulWidget {
  final String label, value;
  final String? min, max;
  final bool clearable;
  final ValueChanged<String> changed;
  const _DateField(
    this.label,
    this.value,
    this.changed,
    this.min,
    this.max,
    this.clearable,
  );
  @override
  State<_DateField> createState() => _DateFieldState();
}

class _DateFieldState extends State<_DateField> {
  String display(String s) => s.isEmpty ? '' : date(s);
  late final ctrl = TextEditingController(text: display(widget.value));
  String? error;
  String? last;
  @override
  void didUpdateWidget(_DateField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && widget.value != last) {
      final value = widget.value;
      error = null;
      last = value;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.value == value && last == value) {
          ctrl.text = display(value);
        }
      });
    }
  }

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  void pick(String iso) {
    setState(() {
      last = iso;
      ctrl.text = display(iso);
      error = null;
    });
    widget.changed(iso);
  }

  void input(String s) {
    String iso = '';
    if (s.length == 10) {
      try {
        iso = DateFormat(
          'dd/MM/yyyy',
        ).parseStrict(s).toIso8601String().substring(0, 10);
      } catch (_) {}
    }
    final outside =
        iso.isNotEmpty &&
        (widget.min != null && iso.compareTo(widget.min!) < 0 ||
            widget.max != null && iso.compareTo(widget.max!) > 0);
    setState(() {
      error = outside
          ? 'Out of range'
          : s.isNotEmpty && iso.isEmpty && s.length >= 10
          ? 'Invalid date'
          : null;
      last = outside ? '' : iso;
    });
    widget.changed(last!);
  }

  Future<void> calendar() async {
    final min = DateTime.tryParse(widget.min ?? '') ?? DateTime(1900);
    final max = DateTime.tryParse(widget.max ?? '') ?? DateTime(2100, 12, 31);
    if (min.isAfter(max)) {
      toast('Check the date range.');
      return;
    }
    final initial = DateTime.tryParse(widget.value) ?? DateTime.parse(today());
    final day = await showDatePicker(
      context: context,
      firstDate: min,
      lastDate: max,
      initialDate: initial.isBefore(min)
          ? min
          : initial.isAfter(max)
          ? max
          : initial,
    );
    if (mounted && day != null) pick(DateFormat('yyyy-MM-dd').format(day));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (widget.label.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: fieldLabel(widget.label),
        ),
      TextFormField(
        controller: ctrl,
        keyboardType: TextInputType.number,
        onChanged: input,
        validator: (_) =>
            error ??
            (ctrl.text.isNotEmpty && ctrl.text.length != 10
                ? 'DD/MM/YYYY'
                : null),
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(8),
          TextInputFormatter.withFunction((old, v) {
            final s = v.text;
            final d = [
              if (s.isNotEmpty) s.substring(0, s.length.clamp(0, 2)),
              if (s.length > 2) s.substring(2, s.length.clamp(2, 4)),
              if (s.length > 4) s.substring(4),
            ].join('/');
            return TextEditingValue(
              text: d,
              selection: TextSelection.collapsed(offset: d.length),
            );
          }),
        ],
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: 'DD/MM/YYYY',
          hintStyle: const TextStyle(fontSize: 13, color: muted),
          errorText: error,
          contentPadding: const EdgeInsets.symmetric(
            vertical: 12,
            horizontal: 8,
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 32,
            maxHeight: 43,
          ),
          suffixIcon: InkWell(
            onTap: calendar,
            onLongPress: widget.clearable ? () => pick('') : null,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 11, horizontal: 6),
              child: Icon(
                Icons.calendar_today_outlined,
                size: 17,
                color: muted,
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
