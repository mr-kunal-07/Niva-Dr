import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:niva_clinic/core.dart';
import 'package:niva_clinic/followups.dart';
import 'package:niva_clinic/main.dart' show buildTheme;
import 'package:niva_clinic/patients.dart';
import 'package:niva_clinic/patient_rules.dart';

final _patient = <String, dynamic>{
  ...patientDefaults,
  'id': 'demo',
  'name': 'Sample Profile',
  'number': 1001,
  'dob': '2001-05-31',
  'phone': '+919999999999',
  'conditions': 'Prior note',
  'visitCount': 1,
  'lastVisit': '2026-01-03',
  'createdAt': '2025-01-02T00:00:00Z',
  'updatedAt': '2026-01-03T05:00:00Z',
};
const _visit = <String, dynamic>{
  'id': 'v',
  'version': 3,
  'visitedOn': '2026-01-03',
  'complaint': 'Review',
  'totalCharge': '100.50',
  'amountPaid': '50.00',
  'paymentMethod': 'UPI',
  'attachments': [],
};
const _profile = PatientScreen(id: 'demo', query: {});

class _Clinic extends Api {
  final reads = <String>[],
      deleted = <Uri>[],
      posted = <Json>[],
      updated = <Json>[],
      patched = <Json>[],
      routes = <String>[];
  Json patient = {..._patient};
  bool stale = false, inconsistent = false;

  @override
  Future<dynamic> get(String path) async {
    reads.add(path);
    final uri = Uri.parse(path);
    switch (uri.path) {
      case 'patients':
        final matches = uri.queryParameters['archived'] != 'true';
        return {
          'patients': [if (matches) patient],
          'total': matches ? 1 : 0,
        };
      case 'patients/demo':
        return {
          'patient': patient,
          'visits': [_visit],
        };
      case 'patients/demo/draft':
        return {'version': 2, 'updatedAt': '2026-01-03T04:00:00Z'};
      case 'follow-ups':
        final first = uri.queryParameters['page'] == '1';
        return {
          'total': !first && inconsistent ? 12 : 11,
          'items': [
            if (first)
              for (int i = 0; i < 10; i++)
                <String, dynamic>{
                  ...patient,
                  'name': 'Previous $i',
                  'id': 'p$i',
                  'number': 1002 + i,
                  'followUp': today(-2),
                }
            else
              <String, dynamic>{...patient, 'followUp': today(1)},
          ],
        };
      case 'reminders':
        return {
          'total': 1,
          'channels': <String, dynamic>{'whatsapp': true, 'sms': false},
          'reminders': [
            <String, dynamic>{
              'id': 'r',
              'channel': 'sms',
              'followUp': today(2),
              'dueAt': '${today(1)}T04:30:00Z',
              'status': 'scheduled',
              'patientId': 'demo',
              'patientName': _patient['name'],
              'number': 1001,
            },
          ],
        };
    }
    throw StateError('Unexpected read $path');
  }

  @override
  Future<dynamic> delete(String path) async {
    deleted.add(Uri.parse(path));
    if (stale) throw ApiError('Patient changed', 409);
    return {};
  }

  @override
  Future<dynamic> put(String path, Object data) async {
    if (path != 'patients/demo') throw StateError('Unexpected update $path');
    updated.add(data as Json);
    patient = {...patient, ...data};
    return patient;
  }

  @override
  Future<dynamic> post(String path, [Object? data]) async {
    if (!['patients', 'reminders'].contains(path))
      throw StateError('Unexpected insert $path');
    posted.add(data as Json);
    return {...patient, ...data};
  }

  @override
  Future<dynamic> patch(String path, Object data) async {
    if (path != 'reminders/r') throw StateError('Unexpected action $path');
    patched.add(data as Json);
    return {};
  }
}

Future<_Clinic> _launch(
  WidgetTester t,
  Widget screen, {
  double width = 320,
  _Clinic? client,
}) async {
  final old = api;
  final db = client ?? _Clinic();
  api = db;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, width > 360 ? 844 : 568);
  addTearDown(() {
    api = old;
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: screen),
      onGenerateRoute: (s) {
        db.routes.add(s.name!);
        return MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Next page')),
        );
      },
    ),
  );
  await t.pumpAndSettle();
  return db;
}

Future<void> _tap(WidgetTester t, String label, {bool tooltip = false}) async {
  final target = (tooltip ? find.byTooltip(label) : find.text(label)).last;
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));
  test('Indian mobile normalization and validated international numbers', () {
    for (final n in [
      '(99999) 99999',
      '+91-9999999999',
      '09999999999',
      '00919999999999',
      '919999999999',
    ]) {
      expect(patientPhone(n), _patient['phone']);
    }
    expect(validPatientPhone('+91999999999'), isFalse);
    expect(validPatientPhone('+14155550100'), isTrue);
  });
  test('Unknown payment is excluded and paise are added exactly', () {
    const extra = <String, dynamic>{'totalCharge': '25.55', 'amountPaid': '0'};
    expect(
      patientPayments([
        _visit,
        extra,
        {'totalCharge': '200', 'amountPaid': ''},
      ]),
      (paid: 5000, balance: 7605),
    );
  });
  testWidgets('Directory shows archived state and encodes a mobile search', (
    t,
  ) async {
    final db = await _launch(t, const PatientsScreen());
    expect(find.text('Sample Profile'), findsOneWidget);
    await _tap(t, 'Archived');
    expect(find.text('No archived patients'), findsOneWidget);
    await _tap(t, 'Active');
    await t.enterText(find.byType(TextField), '+91 99999');
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    expect(Uri.parse(db.reads.last).queryParameters['q'], '+91 99999');
    await _tap(t, 'Record visit for Sample Profile', tooltip: true);
    expect(db.routes.single, '/patients/demo?visit=1');
  });
  testWidgets(
    'Small registration validates dates, offers photos and returns to walk-in',
    (t) async {
      final db = await _launch(
        t,
        const PatientFormScreen(query: {'walkin': '1'}),
      );
      expect(find.text('+91'), findsOneWidget);
      expect(find.text('After registration'), findsNothing);
      await t.enterText(find.byType(TextFormField).at(0), 'New Patient');
      await t.enterText(find.byType(TextFormField).at(1), '9876543210');
      await t.enterText(find.byType(TextFormField).at(2), '31022003');
      await t.pumpAndSettle();
      expect(find.text('Invalid date'), findsWidgets);
      await t.enterText(find.byType(TextFormField).at(2), '29022004');
      await t.pumpAndSettle();
      await _tap(t, 'Upload photo');
      expect(find.text('Take photo'), findsOneWidget);
      expect(find.text('Choose photo'), findsOneWidget);
      await _tap(t, 'Close', tooltip: true);
      await _tap(t, 'Register patient');
      expect(db.posted.single['phone'], '+919876543210');
      expect(db.posted.single['dob'], '2004-02-29');
      expect(db.routes.single, '/appointments?patient=demo&walkin=1');
    },
  );
  testWidgets(
    'Changing mobile revokes consent and preserves the prior record version',
    (t) async {
      final db = await _launch(
        t,
        PatientFormScreen(
          query: {},
          patient: {..._patient, 'smsConsent': true, 'whatsappConsent': true},
        ),
        width: 390,
      );
      await t.enterText(find.byType(TextFormField).at(1), '9987654321');
      await t.pumpAndSettle();
      await _tap(t, 'Save changes');
      expect(
        db.updated.single,
        containsPair('updatedAt', _patient['updatedAt']),
      );
      expect(db.updated.single, containsPair('whatsappConsent', false));
      expect(db.updated.single, containsPair('smsConsent', false));
      expect(db.updated.single, containsPair('conditions', 'Prior note'));
    },
  );
  testWidgets(
    'Profile supports every tab and can add consent without changing medical history',
    (t) async {
      final db = await _launch(t, _profile);
      expect(find.text('Resume draft'), findsOneWidget);
      await _tap(t, 'Payments');
      expect(find.text('Edit payment'), findsOneWidget);
      await _tap(t, 'Reports');
      await _tap(t, 'Details');
      await _tap(t, 'Manage consent');
      await _tap(t, 'WhatsApp');
      await _tap(t, 'Save consent');
      expect(db.updated.single, containsPair('whatsappConsent', true));
      expect(db.updated.single, containsPair('conditions', 'Prior note'));
      expect(db.updated.single.containsKey('photo'), isFalse);
    },
  );
  testWidgets('Visit deletion only after confirmation includes version', (
    t,
  ) async {
    final db = await _launch(t, _profile, width: 390);
    await _tap(t, 'More visit actions', tooltip: true);
    await _tap(t, 'Delete visit');
    expect(db.deleted, isEmpty);
    await _tap(t, 'Delete visit');
    expect(db.deleted.single.toString(), 'patients/demo/visits/v?version=3');
  });
  testWidgets(
    'Patient deletion freezes the snapshot and refuses stale retries',
    (t) async {
      final db = await _launch(t, _profile, client: _Clinic()..stale = true);
      await _tap(t, 'More patient actions', tooltip: true);
      await _tap(t, 'Delete patient');
      await t.enterText(find.byType(TextField), 'NV-9999');
      await t.pumpAndSettle();
      await _tap(t, 'Delete patient');
      expect(db.deleted, isEmpty);
      await t.enterText(find.byType(TextField), 'NV-1001');
      await t.pumpAndSettle();
      await _tap(t, 'Delete patient');
      expect(db.deleted.single.queryParameters, {
        'updatedAt': _patient['updatedAt'],
        'confirmation': 'NV-1001',
        'visitCount': '1',
        'draftVersion': '2',
        'visitVersions': '3',
      });
      expect(find.text('Patient changed'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'NV-1001');
      await t.pumpAndSettle();
      await _tap(t, 'Delete patient');
      expect(db.deleted, hasLength(1));
      expect(db.routes, isEmpty);
    },
  );
  testWidgets(
    'Follow-up counts include page two and cancellation needs explicit confirmation',
    (t) async {
      final db = await _launch(t, const FollowUpsScreen(), width: 390);
      expect(db.reads, contains('follow-ups?page=2'));
      await t.enterText(find.byType(TextField), 'NV-1001');
      await t.pumpAndSettle();
      expect(find.text('Sample Profile'), findsOneWidget);
      await _tap(t, 'Reminder history');
      await _tap(t, 'Cancel');
      expect(db.patched, isEmpty);
      await _tap(t, 'Cancel reminder');
      expect(db.patched.single, {'action': 'cancel'});
    },
  );
  testWidgets(
    'Follow-up pages changed during loading are rejected and retryable',
    (t) async {
      final db = await _launch(
        t,
        const FollowUpsScreen(),
        client: _Clinic()..inconsistent = true,
      );
      expect(find.textContaining('changed while loading'), findsOneWidget);
      db.inconsistent = false;
      await _tap(t, 'Try again');
      expect(find.text('Previous 0'), findsOneWidget);
    },
  );
  testWidgets(
    'New reminder requires consent and sends IST due time only after review',
    (t) async {
      final db = await _launch(t, const FollowUpsScreen());
      await _tap(t, 'Schedule reminder');
      await _tap(t, 'Sample Profile');
      expect(find.textContaining('Consent is required'), findsOneWidget);
      expect(db.posted, isEmpty);
      await _tap(t, 'Manage consent');
      await _tap(t, 'SMS');
      await _tap(t, 'Save consent');
      expect(find.textContaining('SMS delivery is off.'), findsOneWidget);
      await _tap(t, 'Schedule reminder');
      expect(db.posted.single, {
        'channel': 'sms',
        'patientId': 'demo',
        'followUp': today(2),
        'dueAt': '${today(1)}T10:00:00+05:30',
      });
    },
  );
  testWidgets(
    'Returning to a saved profile allows successful deletion only with the matching ID',
    (t) async {
      final db = await _launch(t, _profile, width: 390);
      await _tap(t, 'More patient actions', tooltip: true);
      await _tap(t, 'Delete patient');
      await t.enterText(find.byType(TextField), 'NV-1001');
      await t.pumpAndSettle();
      await _tap(t, 'Delete patient');
      expect(db.routes.single, '/patients');
      expect(db.deleted.single.path, 'patients/demo');
    },
  );
  testWidgets(
    'Archived patient restoration keeps visit and consent editing off until confirmed',
    (t) async {
      final db = await _launch(
        t,
        _profile,
        client: _Clinic()..patient = {..._patient, 'archived': true},
      );
      expect(find.text('Record visit'), findsNothing);
      expect(find.text('Edit visit'), findsNothing);
      await _tap(t, 'More patient actions', tooltip: true);
      expect(find.text('Manage consent'), findsNothing);
      await _tap(t, 'Restore');
      expect(db.updated, isEmpty);
      await _tap(t, 'Restore profile');
      expect(db.updated.single['archived'], false);
      expect(find.text('Record visit'), findsOneWidget);
    },
  );
  testWidgets(
    'Rescheduling keeps the existing channel and converts UTC to IST without drift',
    (t) async {
      final db = await _launch(t, PatientReminders(patient: _patient));
      await _tap(t, 'Reschedule');
      expect(find.text('10:00'), findsOneWidget);
      await _tap(t, 'Reschedule');
      expect(db.patched.single, {
        'action': 'reschedule',
        'followUp': today(2),
        'dueAt': '${today(1)}T10:00:00+05:30',
      });
    },
  );
  testWidgets(
    'Visit suggestion opens with the prior day at 10 IST and checks consent',
    (t) async {
      final db = await _launch(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => scheduleReminder(context, {
              ..._patient,
              'whatsappConsent': true,
            }, today(5)),
            child: const Text('Open'),
          ),
        ),
      );
      await _tap(t, 'Open');
      await _tap(t, 'Schedule reminder');
      expect(db.posted.single, {
        'patientId': 'demo',
        'channel': 'whatsapp',
        'followUp': today(5),
        'dueAt': '${today(4)}T10:00:00+05:30',
      });
    },
  );
}
