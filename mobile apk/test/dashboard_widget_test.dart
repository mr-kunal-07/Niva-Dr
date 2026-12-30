import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:niva_clinic/core.dart';
import 'package:niva_clinic/dashboard.dart';
import 'package:niva_clinic/main.dart' show buildTheme;

class _HomeApi extends Api {
  final reads = <String>[];
  bool empty = false;
  static const patient = <String, dynamic>{
    'id': 'patient',
    'name': 'Sample Patient',
    'number': 1001,
    'phone': '+919999999999',
    'visitCount': 12,
  };
  @override
  Future<dynamic> get(String path) async {
    reads.add(path);
    if (path.startsWith('dashboard?')) {
      final params = Uri.parse(path).queryParameters;
      final n = switch (params['period']) {
        'day' || 'yesterday' => 1,
        'month' => 30,
        'custom' =>
          DateTime.parse(
                params['to']!,
              ).difference(DateTime.parse(params['from']!)).inDays +
              1,
        _ => 7,
      };
      return <String, dynamic>{
        'visits': empty ? 0 : 8,
        'newPatients': empty ? 0 : 3,
        'patients': empty ? 0 : 10,
        'uniquePatients': empty ? 0 : 6,
        'paid': empty ? 0 : 560.50,
        'previousVisits': 8,
        'previousPatients': 3,
        'previousPaid': 0,
        'followUps': empty ? 0 : 3,
        'overdue': empty ? 0 : 2,
        'dueToday': [if (!empty) patient],
        'recent': [if (!empty) patient],
        'trend': List.generate(
          n,
          (i) => <String, dynamic>{
            'label': date(today(i - n + 1)),
            'paid': i * 11.75,
            'visits': i,
            'patients': n - i,
          },
        ),
      };
    }
    if (path.startsWith('appointments?'))
      return {
        'appointments': [
          if (!empty)
            <String, dynamic>{
              'id': 'a',
              'name': 'Scheduled Patient',
              'time': '09:15',
              'status': 'in_consultation',
              'date': today(),
            },
          <String, dynamic>{
            'id': 'b',
            'name': 'Finished Patient',
            'time': '11:00',
            'status': 'completed',
            'date': today(),
          },
        ],
      };
    if (path.startsWith('reminders?'))
      return {
        'reminders': [
          if (!empty)
            <String, dynamic>{
              'patientId': 'patient',
              'patientName': 'Sample Patient',
              'channel': 'sms',
              'dueAt': '2026-01-01T08:00:00Z',
            },
        ],
      };
    if (path.startsWith('patients?'))
      return {
        'patients': [if (!empty) patient],
      };
    throw StateError('Unexpected GET $path');
  }
}

Future<_HomeApi> _launch(
  WidgetTester t, {
  double width = 320,
  bool empty = false,
}) async {
  final previous = api;
  final fake = _HomeApi()..empty = empty;
  api = fake;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, width > 360 ? 844 : 568);
  addTearDown(() {
    api = previous;
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: const Scaffold(body: DashboardScreen()),
    ),
  );
  await t.pumpAndSettle();
  return fake;
}

Future<void> _tap(WidgetTester t, String label) async {
  final finder = find.text(label).first;
  await Scrollable.ensureVisible(t.element(finder), alignment: 0.5);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'Compact dashboard filters closed appointments and shows notification totals',
    (t) async {
      final fake = await _launch(t);
      expect(fake.reads, contains('dashboard?period=week'));
      expect(find.text('Scheduled Patient'), findsOneWidget);
      expect(find.text('Finished Patient'), findsNothing);
      expect(find.text('₹560.5'), findsOneWidget);
      await t.tap(find.byTooltip('Notifications, 4 active items'));
      await t.pumpAndSettle();
      expect(find.text('1 appointments remaining today'), findsOneWidget);
      expect(find.text('1 follow-ups today · 2 overdue'), findsOneWidget);
      expect(find.text('01/01/2026, 1:30 PM · sms'), findsOneWidget);
    },
  );
  testWidgets('Metrics drill down and 30-day chart supports daily breakdown', (
    t,
  ) async {
    final fake = await _launch(t, width: 390);
    await _tap(t, 'Patients seen');
    expect(find.text('Previous 7 days'), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    await _tap(t, '30D');
    expect(fake.reads.last, 'dashboard?period=month');
    await _tap(t, 'Daily breakdown');
    expect(find.text(date(today(-29))), findsWidgets);
    expect(find.text('Paid'), findsOneWidget);
  });
  testWidgets(
    'Custom period rejects ranges beyond 366 days then renders valid charts',
    (t) async {
      final fake = await _launch(t, width: 390);
      await _tap(t, 'Custom');
      await t.enterText(find.byType(TextFormField).first, date(today(-366)));
      await t.pumpAndSettle();
      expect(find.textContaining('up to 366 days'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).first, date(today(-365)));
      await t.pumpAndSettle();
      expect(
        fake.reads.last,
        'dashboard?period=custom&from=${today(-365)}&to=${today()}',
      );
      expect(find.text('Daily breakdown'), findsOneWidget);
    },
  );
  testWidgets(
    'Empty clinic offers registration and searches safely with special characters',
    (t) async {
      final fake = await _launch(t, empty: true);
      expect(find.text('Queue is clear'), findsOneWidget);
      expect(find.text('None due today'), findsOneWidget);
      expect(find.text('Register patient'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'A&B');
      await t.pump(const Duration(milliseconds: 230));
      await t.pumpAndSettle();
      expect(fake.reads.last, 'patients?limit=5&q=A%26B');
      expect(find.text('No matches · Add patient'), findsOneWidget);
    },
  );
}
