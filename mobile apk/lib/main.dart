import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'appointments.dart';
import 'patients.dart';
import 'followups.dart';
import 'dashboard.dart';
import 'account.dart';
import 'core.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final stored = await Native.address();
  if (stored.isNotEmpty) {
    try {
      api.origin = parseOrigin(stored);
    } on ApiError {}
  }
  runApp(const NivaApp());
}

ThemeData buildTheme() {
  const stroke = OutlineInputBorder(
    borderSide: BorderSide(color: Color(0xffc6dcd7)),
    borderRadius: corners,
  );
  const round = RoundedRectangleBorder(borderRadius: corners);
  const shade = Color(0xff08705d);
  final scheme = ColorScheme.fromSeed(seedColor: green).copyWith(
    primary: shade,
    onPrimary: Colors.white,
    secondary: green,
    surface: Colors.white,
    onSurface: ink,
    onSurfaceVariant: muted,
    outline: muted,
    outlineVariant: line,
    primaryContainer: mint,
    error: const Color(0xffaf3229),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Inter',
  );
  return base.copyWith(
    scaffoldBackgroundColor: paper,
    dividerColor: line,
    dividerTheme: const DividerThemeData(color: line, thickness: 1, space: 1),
    textTheme: base.textTheme.copyWith(
      bodyLarge: const TextStyle(fontFamily: 'Inter', fontSize: 15, color: ink),
      bodyMedium: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 14,
        height: 1.35,
        color: ink,
      ),
      bodySmall: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 12,
        color: muted,
      ),
      titleLarge: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -.65,
        color: ink,
      ),
      titleMedium: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -.4,
        color: ink,
      ),
    ),
    iconTheme: const IconThemeData(size: 19, color: green),
    appBarTheme: const AppBarThemeData(
      backgroundColor: Colors.white,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: ink,
        fontSize: 17,
        fontFamily: 'Inter',
        fontWeight: FontWeight.w600,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        iconSize: 20,
        foregroundColor: green,
        minimumSize: const Size(42, 42),
        shape: round,
      ),
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      hintStyle: TextStyle(color: Color(0xff839893), fontSize: 14),
      contentPadding: EdgeInsets.symmetric(horizontal: 11, vertical: 13),
      errorMaxLines: 3,
      border: stroke,
      enabledBorder: stroke,
      focusedBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: BorderSide(color: Color(0xff0dae86), width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: BorderSide(color: Colors.red),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: round,
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        textStyle: const TextStyle(
          fontSize: 14,
          fontFamily: 'Inter',
          fontWeight: FontWeight.w600,
        ),
        backgroundColor: shade,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xff2d554e),
        shape: round,
        minimumSize: const Size(40, 44),
        side: const BorderSide(color: Color(0xffcddfdb)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        textStyle: const TextStyle(
          fontSize: 13,
          fontFamily: 'Inter',
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: round,
        minimumSize: const Size(32, 42),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    dialogTheme: const DialogThemeData(
      shape: round,
      backgroundColor: Colors.white,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Color(0xff133f36),
      shape: round,
      behavior: SnackBarBehavior.floating,
    ),
    cardTheme: const CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: corners,
        side: BorderSide(color: line),
      ),
    ),
  );
}

class NivaApp extends StatefulWidget {
  const NivaApp({super.key});
  @override
  State<NivaApp> createState() => _App();
}

class _App extends State<NivaApp> with WidgetsBindingObserver {
  Timer? timer;
  bool checking = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    api.onExpired = expire;
    timer = Timer.periodic(const Duration(minutes: 1), (_) => check());
  }

  void expire() {
    navigator.currentState?.pushNamedAndRemoveUntil('/login', (_) => false);
    toast('Session expired. Sign in again.');
  }

  Future<void> check() async {
    if (checking || api.email.isEmpty) return;
    checking = true;
    final current = api.email;
    try {
      final r = await api.get('session');
      if (r['user'] == null && current == api.email) {
        api.reset();
        expire();
      }
    } catch (_) {
    } finally {
      checking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    api.onExpired = null;
    super.dispose();
  }

  Route<dynamic> route(RouteSettings settings) {
    final uri = Uri.parse(settings.name ?? '/');
    final seg = uri.pathSegments;
    Widget body;
    if (seg.length == 2 && seg.first == 'book') {
      body = PublicBookingScreen(token: seg.last);
    } else if (api.email.isEmpty || uri.path == '/login') {
      body = const LoginScreen();
    } else {
      body = Shell(uri: uri);
    }
    return MaterialPageRoute(settings: settings, builder: (_) => body);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Niva Clinic',
    debugShowCheckedModeBanner: false,
    navigatorKey: navigator,
    scaffoldMessengerKey: messenger,
    theme: buildTheme(),
    onGenerateRoute: route,
  );
}

class Shell extends StatelessWidget {
  final Uri uri;
  const Shell({super.key, required this.uri});
  static const destinations = [
    ('/', 'Home', Icons.grid_view_outlined),
    ('/appointments', 'Calendar', Icons.calendar_month_outlined),
    ('/patients', 'Patients', Icons.people_outline),
    ('/follow-ups', 'Follow-ups', Icons.notifications_none),
    ('/profile', 'Profile', Icons.account_circle_outlined),
  ];
  Widget screen() {
    final path = uri.pathSegments, q = uri.queryParameters;
    if (path.isEmpty) return DashboardScreen();
    switch (path.first) {
      case 'patients':
        if (path.length == 1) return const PatientsScreen();
        if (path[1] == 'new') return PatientFormScreen(query: q);
        if (path.length == 3 && path[2] == 'edit')
          return EditLoader(id: path[1]);
        return PatientScreen(id: path[1], query: q);
      case 'appointments':
        return AppointmentsScreen(query: q);
      case 'profile':
        return const AccountScreen();
      case 'follow-ups':
        return FollowUpsScreen();
      default:
        return DashboardScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final section = uri.pathSegments.isEmpty
        ? '/'
        : '/${uri.pathSegments.first}';
    final compact = MediaQuery.sizeOf(context).width < 355;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 80;
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(58),
        child: Material(
          color: Colors.white,
          child: SafeArea(
            bottom: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              height: 58,
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: line)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => uri.path == '/profile'
                          ? null
                          : go(context, '/profile'),
                      child: ValueListenableBuilder<int>(
                        valueListenable: profileChanged,
                        builder: (ctx, _, _) {
                          final logo = api.profile['logo'] ?? '';
                          final name = api.profile['clinicName'] ?? '';
                          return Row(
                            children: [
                              if (logo != '')
                                Padding(
                                  padding: const EdgeInsets.only(right: 7),
                                  child: ClipRRect(
                                    borderRadius: corners,
                                    child: Image.memory(
                                      base64Decode(logo.split(',').last),
                                      width: 34,
                                      height: 34,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Text(
                                  name == '' ? 'Clinic portal' : name,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -.3,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  if (uri.path != '/patients/new')
                    FilledButton.icon(
                      onPressed: () => go(context, '/patients/new'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text(
                        'Add patient',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: SafeArea(top: false, bottom: false, child: screen()),
      bottomNavigationBar: keyboard
          ? null
          : Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: line)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 5,
                  ),
                  child: Row(
                    children: destinations.map((d) {
                      final active = d.$1 == section;
                      return Expanded(
                        flex: d.$1 == '/follow-ups' ? 118 : 100,
                        child: Semantics(
                          button: true,
                          selected: active,
                          child: InkWell(
                            borderRadius: corners,
                            onTap: () {
                              if (uri.path == d.$1 && !uri.hasQuery) return;
                              if (d.$1 == '/') {
                                Navigator.of(
                                  context,
                                ).pushNamedAndRemoveUntil('/', (_) => false);
                              } else if (uri.path == '/') {
                                go(context, d.$1);
                              } else {
                                Navigator.of(context).pushNamedAndRemoveUntil(
                                  d.$1,
                                  (r) => r.settings.name == '/',
                                );
                              }
                            },
                            child: AnimatedContainer(
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 150),
                              height: 53,
                              decoration: BoxDecoration(
                                color: active ? mint : Colors.transparent,
                                borderRadius: corners,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    d.$3,
                                    color: active ? green : muted,
                                    size: 22,
                                  ),
                                  const SizedBox(height: 4),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      d.$2,
                                      maxLines: 1,
                                      style: TextStyle(
                                        color: active ? green : muted,
                                        letterSpacing: -.3,
                                        fontSize: compact ? 11 : 12,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ),
    );
  }
}

class EditLoader extends StatefulWidget {
  const EditLoader({super.key, required this.id});
  final String id;
  @override
  State<EditLoader> createState() => _EditLoaderState();
}

class _EditLoaderState extends State<EditLoader> {
  late Future<dynamic> item = api.get('patients/${widget.id}');
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: item,
    builder: (ctx, s) {
      if (s.hasError)
        return emptyState(
          Icons.error_outline,
          'Could not load patient',
          '${s.error}',
          action: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Go back'),
          ),
        );
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      return PatientFormScreen(patient: s.data['patient'], query: const {});
    },
  );
}
