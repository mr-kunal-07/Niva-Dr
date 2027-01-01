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
  api.restoreAddress(await Native.address());
  await api.restoreSession();
  runApp(const NivaApp());
}

ThemeData buildTheme() {
  const inputStroke = OutlineInputBorder(
    borderSide: BorderSide(color: stroke),
    borderRadius: corners,
  );
  const round = RoundedRectangleBorder(borderRadius: corners);
  // The deeper orange is readable on white for links, controls and focus.
  // The brighter brand shade is reserved for filled actions with dark text.
  final scheme = ColorScheme.fromSeed(seedColor: brandOrange).copyWith(
    primary: accent,
    onPrimary: Colors.white,
    primaryContainer: accentTint,
    onPrimaryContainer: accent,
    secondary: accent,
    onSecondary: Colors.white,
    secondaryContainer: accentTint,
    onSecondaryContainer: accent,
    surface: Colors.white,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: paper,
    surfaceContainer: paper,
    surfaceContainerHigh: layer,
    surfaceContainerHighest: line,
    surfaceTint: Colors.transparent,
    onSurface: ink,
    onSurfaceVariant: muted,
    outline: muted,
    outlineVariant: line,
    error: danger,
    onError: Colors.white,
    errorContainer: dangerTint,
    onErrorContainer: danger,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Inter',
  );
  return base.copyWith(
    scaffoldBackgroundColor: paper,
    dividerColor: line,
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: Color(0x33f97316),
      selectionHandleColor: accent,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
    ),
    datePickerTheme: const DatePickerThemeData(
      backgroundColor: Colors.white,
      shape: round,
      headerBackgroundColor: accentTint,
      headerForegroundColor: heading,
    ),
    timePickerTheme: const TimePickerThemeData(
      backgroundColor: Colors.white,
      shape: round,
    ),
    popupMenuTheme: const PopupMenuThemeData(color: Colors.white, shape: round),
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
        letterSpacing: -.5,
        color: heading,
      ),
      titleMedium: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -.25,
        color: heading,
      ),
    ),
    iconTheme: const IconThemeData(size: 19, color: accent),
    appBarTheme: const AppBarThemeData(
      backgroundColor: Colors.white,
      foregroundColor: heading,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: heading,
        fontSize: 17,
        fontFamily: 'Inter',
        fontWeight: FontWeight.w600,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        iconSize: 20,
        foregroundColor: accent,
        minimumSize: const Size(44, 44),
        shape: round,
      ),
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      hintStyle: TextStyle(color: muted, fontSize: 14),
      prefixIconColor: muted,
      suffixIconColor: muted,
      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      errorMaxLines: 3,
      border: inputStroke,
      enabledBorder: inputStroke,
      focusedBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: BorderSide(color: accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: BorderSide(color: danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: BorderSide(color: danger, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: round,
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        textStyle: const TextStyle(
          fontSize: 14,
          fontFamily: 'Inter',
          fontWeight: FontWeight.w600,
        ),
        backgroundColor: brandOrange,
        foregroundColor: onOrange,
        disabledBackgroundColor: line,
        disabledForegroundColor: muted,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        backgroundColor: Colors.white,
        shape: round,
        minimumSize: const Size(44, 44),
        side: const BorderSide(color: stroke),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
        minimumSize: const Size(32, 44),
        foregroundColor: accent,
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
      backgroundColor: ink,
      actionTextColor: Color(0xffffbd82),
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
        try {
          await api.clearSession();
        } finally {
          expire();
        }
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
        preferredSize: const Size.fromHeight(56),
        child: Material(
          color: Colors.white,
          child: SafeArea(
            bottom: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              height: 56,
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
                              ClipRRect(
                                borderRadius: corners,
                                child: logo == ''
                                    ? Image.asset(
                                        'assets/niva.png',
                                        width: 32,
                                        height: 32,
                                      )
                                    : Image.memory(
                                        base64Decode(logo.split(',').last),
                                        width: 32,
                                        height: 32,
                                      ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name == '' ? 'Clinic portal' : name,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: heading,
                                    fontWeight: FontWeight.w700,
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
                    vertical: 4,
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
                              height: 50,
                              decoration: BoxDecoration(
                                color: active ? accentTint : Colors.transparent,
                                borderRadius: corners,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    d.$3,
                                    color: active ? accent : muted,
                                    size: 22,
                                  ),
                                  const SizedBox(height: 3),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      d.$2,
                                      maxLines: 1,
                                      style: TextStyle(
                                        color: active ? accent : muted,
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
