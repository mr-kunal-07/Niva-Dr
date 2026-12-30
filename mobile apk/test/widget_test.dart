import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:niva_clinic/core.dart';
import 'package:niva_clinic/main.dart';

class TestAccount extends Api {
  bool setup = false, online = true, expired = false;
  final List<String> requests = [];
  @override
  Future<dynamic> get(String path) async {
    if (!online) throw ApiError('Clinic unavailable');
    if (path == 'session')
      return <String, dynamic>{
        'setup': setup,
        if (!expired && email.isNotEmpty) 'user': {'email': email},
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
  Future<void> mount(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 650);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(const NivaApp());
    await t.pumpAndSettle();
  }

  Future<void> login(WidgetTester t, String password) async {
    await t.enterText(find.byType(TextField).first, 'doctor@example.test');
    await t.enterText(find.byType(TextField).last, password);
    await t.tap(find.byType(FilledButton).first);
    await t.pumpAndSettle();
  }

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
