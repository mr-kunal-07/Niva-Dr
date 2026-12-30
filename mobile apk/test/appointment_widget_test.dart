import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:niva_clinic/appointments.dart';
import 'package:niva_clinic/core.dart';
import 'package:niva_clinic/main.dart' show buildTheme;

class _AppointmentsApi extends Api {
  final reads = <String>[];
  final writes = <Json>[];
  final patient = <String, dynamic>{
    'name': 'Sample Patient',
    'number': 1001,
    'id': 'p',
    'phone': '+919999999999',
  };
  late Json appointment = {
    ...patient,
    'id': 'a',
    'patientId': 'p',
    'version': 1,
    'status': 'scheduled',
    'date': today(),
    'source': 'clinic',
    'reason': 'Review',
    'duration': 15,
    'time': '09:00',
  };
  @override
  Future<dynamic> get(String path) async {
    reads.add(path);
    if (path == 'appointments/settings') {
      return <String, dynamic>{
        'enabled': false,
        'version': 1,
        'duration': 15,
        'days': List.generate(
          7,
          (_) => <String, dynamic>{
            'open': true,
            'start': '09:00',
            'end': '17:00',
          },
        ),
        'blocked': <String>[],
      };
    }
    if (path.startsWith('appointments?'))
      return {
        'appointments': [appointment],
      };
    if (path.startsWith('patients?'))
      return {
        'patients': [patient],
      };
    if (path.startsWith('book/') || path.startsWith('appointments/slots?'))
      return {
        'duration': 15,
        'slots': ['10:00', '12:15', '18:30'],
        'clinicName': 'Sample Clinic',
      };
    throw StateError('Unexpected GET $path');
  }

  @override
  Future<dynamic> post(String path, [Object? data]) async {
    writes.add(data as Json);
    return <String, dynamic>{
      ...appointment,
      ...data,
      if (data['walkIn'] == true) ...{'source': 'walk_in', 'status': 'waiting'},
    };
  }

  @override
  Future<dynamic> patch(String path, Object data) async {
    writes.add(data as Json);
    appointment = {...appointment, ...data, 'version': 2};
    return appointment;
  }

  @override
  Future<dynamic> put(String path, Object data) async {
    if (path != 'appointments/settings')
      throw StateError('Unexpected PUT $path');
    writes.add(data as Json);
    return <String, dynamic>{...data, 'version': 2};
  }
}

Future<_AppointmentsApi> _launch(
  WidgetTester t, {
  Widget? page,
  double width = 320,
}) async {
  final old = api;
  final fake = _AppointmentsApi();
  api = fake;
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
      home: page ?? const Scaffold(body: AppointmentsScreen(query: {})),
    ),
  );
  await t.pumpAndSettle();
  return fake;
}

Future<void> _tap(WidgetTester t, String title) async {
  final target = find.text(title).last;
  await Scrollable.ensureVisible(t.element(target), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'Appointment deep link reschedules then cancellation requires confirmation',
    (t) async {
      final fake = await _launch(
        t,
        page: const Scaffold(
          body: AppointmentsScreen(query: {'appointment': 'a'}),
        ),
      );
      await _tap(t, 'Reschedule');
      expect(fake.reads.last, endsWith('&exclude=a'));
      await _tap(t, 'Evening');
      await _tap(t, '6:30 pm');
      await _tap(t, 'Save changes');
      expect(fake.writes.single, {
        'version': 1,
        'date': today(),
        'time': '18:30',
      });
      await _tap(t, 'Done');
      await _tap(t, 'Sample Patient');
      await _tap(t, 'Cancel appointment');
      expect(fake.writes.length, 1);
      await _tap(t, 'Confirm cancellation');
      expect(fake.writes.last, {'version': 2, 'status': 'cancelled'});
    },
  );
  testWidgets(
    'Availability guards duration, sets doctor hours, and blocks a holiday',
    (t) async {
      final fake = await _launch(t, width: 390);
      await t.tap(find.byTooltip('More appointment options'));
      await t.pumpAndSettle();
      await _tap(t, 'Availability');
      final fields = find.byType(TextFormField);
      await t.enterText(fields.first, '181');
      await _tap(t, 'Save availability');
      expect(fake.writes, isEmpty);
      expect(find.text('Use 5–180 minutes.'), findsOneWidget);
      await t.enterText(fields.first, '20');
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await _tap(t, 'Doctor hours');
      expect(find.text('Monday'), findsNWidgets(2));
      await _tap(t, 'Monday');
      await t.enterText(fields.last, date(today(1)));
      await t.pumpAndSettle();
      await _tap(t, 'Block date');
      await _tap(t, 'Save availability');
      final sent = fake.writes.single;
      expect(sent['duration'], 20);
      expect(sent['blocked'], [today(1)]);
      expect(sent['days'][1]['doctorStart'], '09:00');
    },
  );
  test('Appointment times handle midnight and noon', () {
    expect(appointmentTime('00:30'), '12:30 am');
    expect(appointmentTime('12:00'), '12:00 pm');
    expect(appointmentTime('23:45'), '11:45 pm');
  });
  testWidgets(
    'Compact calendar changes range and checks in a patient with version guard',
    (t) async {
      final fake = await _launch(t);
      await _tap(t, 'Month');
      final range = Uri.parse(fake.reads.last).queryParameters;
      expect(range['from'], endsWith('-01'));
      expect(DateTime.parse(range['to']!).add(const Duration(days: 1)).day, 1);
      await _tap(t, 'Week');
      final week = Uri.parse(fake.reads.last).queryParameters;
      expect(DateTime.parse(week['from']!).weekday, DateTime.monday);
      expect(DateTime.parse(week['to']!).weekday, DateTime.sunday);
      await _tap(t, 'Day');
      await _tap(t, 'Check in');
      expect(fake.writes.single, {'version': 1, 'status': 'checked_in'});
      expect(find.text('Checked in'), findsWidgets);
    },
  );
  testWidgets('Walk-in registers once without a time slot', (t) async {
    final fake = await _launch(t, width: 390);
    await _tap(t, 'Walk-in');
    await _tap(t, 'Sample Patient');
    await _tap(t, 'Add to queue');
    expect(fake.writes.single, {
      'patientId': 'p',
      'reason': '',
      'walkIn': true,
    });
    expect(find.text('Walk-in registered'), findsOneWidget);
    await _tap(t, 'Done');
  });
  testWidgets(
    'Public booking switches time groups and validates Indian numbers',
    (t) async {
      final fake = await _launch(t, page: PublicBookingScreen(token: 'x' * 43));
      await _tap(t, '10:00 am');
      await _tap(t, 'Afternoon');
      await _tap(t, '12:15 pm');
      final fields = find.byType(TextFormField);
      await t.enterText(fields.at(1), 'Guest Patient');
      await t.enterText(fields.last, '123');
      await _tap(t, 'Confirm booking');
      expect(fake.writes, isEmpty);
      expect(find.textContaining('valid 10-digit'), findsOneWidget);
      await t.enterText(fields.last, '+91 99999 99999');
      await _tap(t, 'Confirm booking');
      expect(fake.writes.single, {
        'date': today(),
        'time': '12:15',
        'name': 'Guest Patient',
        'phone': '+919999999999',
      });
      expect(find.text('Appointment confirmed'), findsOneWidget);
    },
  );
}
