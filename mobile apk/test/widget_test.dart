import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:niva_clinic/core.dart';
import 'package:niva_clinic/main.dart';

class TestAccount extends Api {
  TestAccount({super.clinicUrl});
  Completer<Json>? pendingSession;
  Completer<void>? pendingLogin;
  int sessionRequests = 0;
  bool setup = false, online = true, expired = false;
  bool saved = false;
  @override
  bool get hasSession => saved || super.hasSession;
  @override
  Future<void> clearSession() async {
    saved = false;
    await super.clearSession();
  }

  final List<String> requests = [];
  @override
  Future<dynamic> get(String path) async {
    if (path == 'session') {
      sessionRequests++;
      if (pendingSession != null) return pendingSession!.future;
    }
    if (!online) throw ApiError('Clinic unavailable');
    if (path == 'session')
      return <String, dynamic>{
        'setup': setup,
        if (!expired && (email.isNotEmpty || saved))
          'user': {'email': email.isNotEmpty ? email : 'doctor@example.test'},
      };
    if (path == 'profile')
      return <String, dynamic>{
        'clinicName': 'Test clinic',
        'whatsappNumber': '',
        'version': 2,
      };
    if (path.startsWith('dashboard?'))
      return <String, dynamic>{
        'visits': 0,
        'newPatients': 0,
        'patients': 0,
        'uniquePatients': 0,
        'paid': 0,
        'previousVisits': 0,
        'previousPatients': 0,
        'previousPaid': 0,
        'followUps': 0,
        'overdue': 0,
        'dueToday': [],
        'recent': [],
        'trend': [],
      };
    if (path.startsWith('appointments?')) return {'appointments': []};
    if (path.startsWith('reminders?')) return {'reminders': []};
    throw StateError(path);
  }

  @override
  Future<dynamic> post(String path, [Object? data]) async {
    requests.add(path);
    if (path == 'logout') return {'ok': true};
    if (pendingLogin != null) await pendingLogin!.future;
    if ((data as Json)['password'] != 'synthetic only')
      throw ApiError('Incorrect password', 401);
    setup = false;
    return {'email': data['email']};
  }

  @override
  Future<Json> saveProfile(Map<String, String> text, Uint8List? png) async {
    requests.add('profile');
    expect(text['version'], '2');
    return {...text, 'version': 3};
  }
}

void main() {
  late TestAccount service;
  setUp(() {
    api = service = TestAccount();
  });
  Future<void> mount(WidgetTester t, {bool waiting = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 650);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(const NivaApp());
    if (!waiting) await t.pumpAndSettle();
  }

  Future<void> login(WidgetTester t, String password) async {
    await t.enterText(find.byType(TextField).first, 'doctor@example.test');
    await t.enterText(find.byType(TextField).last, password);
    await t.tap(find.byType(FilledButton).first);
    await t.pumpAndSettle();
  }

  test(
    'Primary actions, links and status text stay legible on their surfaces',
    () {
      final theme = buildTheme();
      final button = theme.filledButtonTheme.style!;
      for (final (text, surface) in [
        (
          button.foregroundColor!.resolve({})!,
          button.backgroundColor!.resolve({})!,
        ),
        (
          destructiveAction.foregroundColor!.resolve({})!,
          destructiveAction.backgroundColor!.resolve({})!,
        ),
        (
          theme.textButtonTheme.style!.foregroundColor!.resolve({})!,
          Colors.white,
        ),
        (theme.inputDecorationTheme.hintStyle!.color!, Colors.white),
        (accent, accentTint),
        (success, successTint),
        (danger, dangerTint),
        (muted, layer),
      ]) {
        final values = [text.computeLuminance(), surface.computeLuminance()]
          ..sort();
        final ratio = (values.last + .05) / (values.first + .05);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: '$text on $surface');
      }
    },
  );

  test('Only HTTPS clinic origins and loopback are accepted', () {
    expect(
      parseOrigin(' https://clinic.example.test/ '),
      'https://clinic.example.test',
    );
    expect(parseOrigin('http://127.0.0.1:8787/'), 'http://127.0.0.1:8787');
    for (final origin in [
      'https://a.test/path',
      'http://192.168.1.11:8787',
      'http://127.0.0.1.evil',
      'file:///tmp',
      'https://user:password@a.test',
      'https://a.test#x',
      'https://a.test?url=2',
      '',
    ]) {
      expect(() => parseOrigin(origin), throwsA(isA<ApiError>()));
    }
  });
  test('Dates stay in the clinic timezone and charges use INR', () {
    expect(date('2026-01-31T19:00:00Z'), '01/02/2026');
    expect(date('2026-02-28'), '28/02/2026');
    expect(money(123456.50), '₹1,23,456.50');
  });
  test(
    'Fresh installs use the built-in server. Explicit saved choices win.',
    () {
      const bundled = String.fromEnvironment('NIVA_CLINIC_URL');
      expect(Api().origin, bundled.isEmpty ? usbOrigin : parseOrigin(bundled));
      final cloud = Api(clinicUrl: 'https://clinic.example.test:443/');
      cloud.restoreAddress('');
      expect(cloud.origin, 'https://clinic.example.test');
      cloud.restoreAddress('https://other.example.test:9443');
      expect(cloud.origin, 'https://other.example.test:9443');
      cloud.restoreAddress(usbOrigin);
      expect(cloud.origin, usbOrigin);
      expect(cloud.clinicOrigin, 'https://clinic.example.test');
      expect(Api(clinicUrl: '').origin, usbOrigin);
      expect(Api(clinicUrl: 'http://remote.example.test').origin, usbOrigin);
      expect(
        Api(clinicUrl: 'https://clinic.example.test/secret').origin,
        usbOrigin,
      );
    },
  );
  testWidgets('Restart checks the saved session before showing the dashboard', (
    t,
  ) async {
    service.saved = true;
    service.pendingSession = Completer<Json>();
    await mount(t, waiting: true);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Opening your clinic'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Test clinic'), findsNothing);
    service.pendingSession!.complete({
      'user': {'email': 'doctor@example.test'},
    });
    await t.pumpAndSettle();
    expect(find.text('Test clinic'), findsOneWidget);
    expect(api.email, 'doctor@example.test');
    expect(service.sessionRequests, 1);
    expect(service.requests, isEmpty);
    expect(navigator.currentState!.canPop(), isFalse);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Revoked session prompts for credentials without showing records',
    (t) async {
      service.saved = true;
      service.expired = true;
      await mount(t);
      expect(service.saved, isFalse);
      expect(api.email, isEmpty);
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Test clinic'), findsNothing);
      expect(service.requests, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('Offline restart keeps the saved session for a safe retry', (
    t,
  ) async {
    service.saved = true;
    service.online = false;
    await mount(t);
    expect(find.text('Retry connection'), findsOneWidget);
    expect(find.text('Test clinic'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(api.email, isEmpty);
    service.online = true;
    await t.ensureVisible(find.text('Retry connection'));
    await t.tap(find.text('Retry connection'));
    await t.pumpAndSettle();
    expect(find.text('Test clinic'), findsOneWidget);
    expect(service.sessionRequests, 2);
    expect(service.requests, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Cold start waits for the session and only sends one login', (
    t,
  ) async {
    api = service = TestAccount(clinicUrl: 'https://clinic.example.test');
    service.pendingSession = Completer<Json>();
    await mount(t, waiting: true);
    await t.pump(const Duration(seconds: 60));
    expect(find.textContaining('90 seconds'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await t.enterText(find.byType(TextField).first, 'doctor@example.test');
    await t.enterText(find.byType(TextField).last, 'synthetic only');
    await t.testTextInput.receiveAction(TextInputAction.done);
    expect(service.requests, isEmpty);
    expect(service.sessionRequests, 1);
    service.pendingSession!.complete({'setup': false});
    await t.pumpAndSettle();
    service.pendingLogin = Completer<void>();
    final submit = t.widget<FilledButton>(find.byType(FilledButton)).onPressed!;
    submit();
    submit();
    expect(service.requests, ['login']);
    service.pendingLogin!.complete();
    await t.pumpAndSettle();
    expect(find.text('Test clinic'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Session timeout offers a safe retry without sending a password',
    (t) async {
      api = service = TestAccount(clinicUrl: 'https://clinic.example.test');
      service.pendingSession = Completer<Json>();
      await mount(t, waiting: true);
      await t.pump(const Duration(seconds: 91));
      await t.pumpAndSettle();
      expect(find.textContaining('did not respond'), findsOneWidget);
      service.pendingSession = null;
      await t.ensureVisible(find.text('Retry connection'));
      await t.tap(find.text('Retry connection'));
      await t.pumpAndSettle();
      expect(service.sessionRequests, 2);
      expect(service.requests, isEmpty);
      expect(find.text('Retry connection'), findsNothing);
    },
  );
  testWidgets(
    'USB stays reachable while waking, and the clinic shortcut restores HTTPS',
    (t) async {
      const cloud = 'https://clinic.example.test';
      api = service = TestAccount(clinicUrl: cloud);
      final oldProbe = service.pendingSession = Completer<Json>();
      const channel = MethodChannel('in.nivaclinic/bridge');
      final bridge =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final addresses = <String>[];
      bridge.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'setAddress');
        addresses.add(call.arguments['value']);
        return null;
      });
      addTearDown(() => bridge.setMockMethodCallHandler(channel, null));
      await mount(t, waiting: true);
      Future<void> tap(String label) async {
        final target = find.text(label);
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }

      await tap('Set up clinic connection');
      await tap('Use USB');
      service.pendingSession = null;
      await tap('Save connection');
      oldProbe.complete({'setup': true});
      await t.pumpAndSettle();
      expect(api.origin, usbOrigin);
      expect(find.text('Create your account'), findsNothing);
      await tap('Secure doctor sign-in · Connection');
      await tap('Use clinic server');
      await tap('Save connection');
      await t.pumpAndSettle();
      expect(addresses, [usbOrigin, cloud]);
      expect(api.origin, cloud);
      expect(service.requests, isEmpty);
    },
  );
  testWidgets('Disconnected server, forbidden insecure address, recovery', (
    t,
  ) async {
    service.online = false;
    await mount(t);
    expect(find.text('Clinic unavailable'), findsOneWidget);
    await t.tap(find.text('Set up clinic connection'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'http://test.test');
    await t.ensureVisible(find.text('Save connection'));
    await t.tap(find.text('Save connection'));
    await t.pumpAndSettle();
    expect(find.textContaining('Use an HTTPS clinic'), findsOneWidget);
    navigator.currentState!.pop();
    await t.pumpAndSettle();
    service.online = true;
    await login(t, 'synthetic only');
    expect(find.text('Test clinic'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Email and password only, retry, edit profile, logout clears navigation',
    (t) async {
      await mount(t);
      expect(find.byType(TextField), findsNWidgets(2));
      await t.tap(find.byTooltip('Show password'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Hide password'), findsOneWidget);
      await login(t, 'incorrect');
      expect(find.text('Incorrect password'), findsOneWidget);
      await login(t, 'synthetic only');
      expect(find.text('Logout'), findsNothing);
      await t.tap(find.text('Profile').last);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'New clinic');
      await t.ensureVisible(find.text('Save profile'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save profile'));
      await t.pumpAndSettle();
      expect(api.profile['clinicName'], 'New clinic');
      await t.drag(find.byType(ListView).first, const Offset(0, 700));
      await t.pumpAndSettle();
      await t.tap(find.text('Logout'));
      await t.pumpAndSettle();
      expect(service.requests, ['login', 'login', 'profile', 'logout']);
      expect(api.email, isEmpty);
      expect(find.text('Sign in'), findsOneWidget);
      expect(navigator.currentState!.canPop(), isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Initial setup requires a strong password and an expired session returns to login',
    (t) async {
      service.setup = true;
      await mount(t);
      await login(t, 'weak');
      expect(service.requests, isEmpty);
      await login(t, 'synthetic only');
      expect(service.requests, ['setup']);
      service.expired = true;
      await t.pump(const Duration(minutes: 1));
      await t.pumpAndSettle();
      expect(api.email, isEmpty);
      expect(find.text('Welcome back'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
