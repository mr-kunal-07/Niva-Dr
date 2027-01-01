import 'dart:async';
import 'dart:convert';
import 'package:image/image.dart' as img;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:niva_clinic/core.dart';
import 'package:niva_clinic/main.dart' show buildTheme;
import 'package:niva_clinic/visits.dart';

const _person = <String, dynamic>{
  'id': 'p',
  'number': 1042,
  'name': 'Synthetic Patient',
  'dob': '1990-01-15',
  'gender': 'Other',
  'archived': false,
};

Json _visit() => {
  'id': 'v',
  'version': 3,
  'visitedOn': today(-1),
  'complaint': 'Routine review',
  'diagnosis': 'Existing finding',
  'treatment': 'Previous treatment',
  'notes': 'Private test note',
  'advice': 'Previous advice',
  'followUp': today(2),
  'totalCharge': '450.00',
  'amountPaid': '300.50',
  'paymentMethod': 'UPI',
  'attachments': [
    {'id': 'f', 'name': 'Lab report.pdf'},
  ],
};

class _Clinic extends Api {
  Json draft = {'version': 0};
  final drafts = <Json>[];
  final deleted = <String>[];
  final templates = <Json>[
    {
      'id': 't',
      'name': 'Test template',
      'complaint': 'Sample reason',
      'notes': 'Sample note',
    },
  ];
  final requests = <String>[];
  bool available = true;
  bool gemini = false;
  Json? reportConfig, reportResponse;
  Completer<void>? waitForReport;
  bool failedReport = false;
  final conversations = <Json>[];
  Json? saved;
  Json? savedTemplate;
  String? reminder;
  Completer<void>? pause;
  final transcriptions = <Completer<String>>[];
  final audio = <String>[];
  final clips = <Uint8List>[];
  @override
  Future<dynamic> get(String path) async {
    if (path == 'consultation-assistant') {
      return reportConfig ??
          {
            'enabled': available,
            'provider': gemini ? 'Gemini' : 'Niva clinic server',
            if (gemini) 'external': true,
          };
    }
    if (path == 'patients/p/draft') return draft;
    if (path == 'consultation-tools') {
      return {
        'templates': templates,
        'suggestions': ['Repeat treatment'],
      };
    }
    if (path == 'patients/p/visits/v/revisions') {
      return [
        {
          ..._visit(),
          'version': 2,
          'createdAt': '2026-01-01T00:00:00Z',
          'complaint': 'Older reason',
        },
      ];
    }
    if (path == 'profile') return {'clinicName': 'Demo clinic'};
    throw StateError('Unexpected GET $path');
  }

  @override
  Future<dynamic> put(String path, Object data) async {
    final body = data as Json;
    if (path == 'patients/p/draft') {
      drafts.add(body);
      await pause?.future;
      if (body['version'] != draft['version'])
        throw ApiError('Stale draft', 409);
      draft = {...body, 'version': draft['version'] + 1};
      return draft;
    }
    if (path == 'patients/p/visits/v') {
      requests.add(path);
      saved = body;
      return body;
    }
    throw StateError('Unexpected PUT $path');
  }

  @override
  Future<dynamic> post(String path, [Object? data]) async {
    requests.add(path);
    if (path == 'consultation-assistant') {
      conversations.add(data as Json);
      await waitForReport?.future;
      if (failedReport) throw ApiError('Unavailable', 503);
      return reportResponse ??
          {
            if (gemini) 'provider': 'Gemini',
            'complaint': 'Synthetic concern',
            'notes': 'Private observation',
            'advice': 'Confirmed advice',
            'medicines': ['Test medicine'],
            'warnings': ['Check the instruction'],
          };
    } else if (path == 'consultation-tools') {
      savedTemplate = data as Json;
    } else if (path == 'patients/p/visits') {
      saved = data as Json;
      return {...saved!, 'version': 1, 'id': 'saved-1'};
    } else {
      throw StateError('Unexpected POST $path');
    }
    return {};
  }

  @override
  Future<dynamic> delete(String path) async {
    deleted.add(path);
    if (path == 'patients/p/draft?version=${draft['version']}') {
      draft = {'version': 0};
    } else if (path == 'consultation-tools/t') {
      templates.clear();
    } else {
      throw StateError('Unexpected DELETE $path');
    }
    return {};
  }

  @override
  Future<String> transcribe(Uint8List pcm, String language) async {
    audio.add(language);
    clips.add(pcm);
    final result = Completer<String>();
    transcriptions.add(result);
    return result.future;
  }

  @override
  Future<Uint8List> bytes(String path) async {
    requests.add(path);
    return Uint8List.fromList([37, 80, 68, 70]);
  }
}

late _Clinic clinic;
final _calls = <MethodCall>[];
bool _liveAvailable = false;
bool _preferLive = true;
Uint8List? _liveBackup;
bool _preferenceFailure = false;
const _channel = MethodChannel('in.nivaclinic/bridge');
Future<dynamic> _bridge(MethodCall call) async {
  _calls.add(call);
  switch (call.method) {
    case 'dictationMode':
      if (_preferenceFailure) throw PlatformException(code: 'unavailable');
      if (call.arguments != null) _preferLive = call.arguments['live'];
      return _preferLive;
    case 'liveStart':
      return _liveAvailable;
    case 'liveStop':
      return _liveBackup;
    case 'liveCancel':
      return null;
    case 'pick':
      if (call.arguments['camera'] == true) {
        return [
          {
            'name': 'page.jpg',
            'mime': 'image/jpeg',
            'bytes': img.encodeJpg(img.Image(width: 220, height: 160)),
          },
        ];
      }
      return List.generate(
        2,
        (_) => {
          'name': 'Lab.pdf',
          'mime': 'application/pdf',
          'bytes': Uint8List.fromList([37, 80, 68, 70]),
        },
      );
    case 'start':
    case 'cancel':
    case 'save':
    case 'sharePrescription':
    case 'printPdf':
      return null;
    case 'stop':
      return Uint8List(32000);
    case 'amplitude':
      return 0.5;
    case 'makePdf':
      return Uint8List(12);
    case 'pdfCount':
      return 2;
    case 'pdfPage':
      throw PlatformException(code: 'badPage');
  }
  throw StateError('Unexpected platform call ${call.method}');
}

Future<void> _show(
  WidgetTester tester, {
  double width = 390,
  Json? edit,
  Widget? child,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 760);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: child == null
            ? Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => openVisit(
                    ctx,
                    _person,
                    [_visit()],
                    editing: edit,
                    onReminder: (s) => clinic.reminder = s,
                  ),
                  child: const Text('Open'),
                ),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: child,
              ),
      ),
    ),
  );
  if (child == null) await _tap(tester, 'Open');
}

Finder _field(String hint) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == hint,
);

Future<void> _tap(WidgetTester t, String label) async {
  await _press(t, find.text(label));
}

Future<void> _press(WidgetTester t, Finder finder) async {
  expect(finder, findsOneWidget);
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, Finder finder, String text) async {
  await t.ensureVisible(finder);
  await t.enterText(finder, text);
  await t.pump();
}

Future<void> _voice(WidgetTester t, String tooltip) async {
  final f = find.byTooltip(tooltip);
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
}

int get _liveSession =>
    _calls.lastWhere((c) => c.method == 'liveStart').arguments['id'];

Future<void> _speech(
  WidgetTester t,
  int id,
  String type, [
  String text = '',
  Uint8List? pcm,
]) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(
          MethodCall('liveSpeech', {
            'id': id,
            'type': type,
            'text': text,
            if (pcm != null) 'pcm': pcm,
          }),
        ),
        (_) {},
      );
  await t.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    clinic = _Clinic();
    clinic.profile = {'clinicName': 'Demo clinic'};
    api = clinic;
    _calls.clear();
    _liveAvailable = false;
    _preferLive = true;
    _preferenceFailure = false;
    _liveBackup = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, _bridge);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });
  testWidgets('Crop, rotate, enhance and upload a synthetic camera page', (
    t,
  ) async {
    await _show(t, width: 320);
    await _type(t, _field('Symptoms or follow-up reason'), 'Demo report');
    await _tap(t, 'Reports');
    final action = find.text('Take report photo');
    await t.ensureVisible(action);
    await t.tap(action);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    Future<void> processUntil(Finder finder) async {
      for (var i = 0; i < 75 && finder.evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
      await t.pumpAndSettle();
    }

    await processUntil(find.byTooltip('Zoom in'));
    await _press(t, find.byTooltip('Zoom in'));
    expect(find.text('150%'), findsOneWidget);
    await _tap(t, '150%');
    await _tap(t, 'Rotate');
    await _tap(t, 'Enhance');
    await _tap(t, 'Crop');
    await t.drag(find.bySemanticsLabel('Crop top left'), const Offset(60, 90));
    await t.pumpAndSettle();
    await _tap(t, 'Done');
    await t.tap(find.text('Use photo'));
    await t.pump();
    await processUntil(find.text('Report name 1'));
    await _tap(t, 'Save visit');
    final attachment = clinic.saved!['attachments'][0];
    expect(attachment['name'], 'Report photo.jpg');
    final encoded = (attachment['data'] as String).split(',').last;
    final page = img.decodeJpg(base64Decode(encoded))!;
    expect(page.width, lessThan(160));
    expect(page.height, lessThan(220));
    expect(page.height, greaterThan(page.width));
  });
  testWidgets(
    'Landscape keyboard keeps the focused consultation field visible',
    (t) async {
      await _show(t, width: 770);
      t.view.physicalSize = const Size(770, 320);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      final reason = _field('Symptoms or follow-up reason');
      await _type(t, reason, 'Before keyboard');
      t.view.viewInsets = const FakeViewPadding(bottom: 200);
      await t.pumpAndSettle();
      await _type(t, reason, 'During keyboard');
      expect(find.text('During keyboard'), findsOneWidget);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await _tap(t, 'Save visit');
      expect(clinic.saved!['complaint'], 'During keyboard');
    },
  );
  for (final width in [320.0, 390.0, 770.0]) {
    testWidgets('Record, correct and schedule a follow-up at width $width', (
      t,
    ) async {
      await _show(t, width: width);
      expect(find.text('Record visit'), findsOneWidget);
      expect(find.byIcon(Icons.mic_none_outlined), findsNWidgets(4));
      await _tap(t, 'Save visit');
      expect(find.text('Enter the reason for the visit.'), findsOneWidget);
      await _tap(t, 'Tools');
      await _tap(t, 'Test template');
      await _tap(t, 'Copy previous medicines');
      await _tap(t, 'Repeat treatment');
      await _type(t, _field('Template name'), 'New test');
      await _tap(t, 'Save template');
      expect(clinic.savedTemplate!['notes'], 'Sample note');
      await _press(t, find.byTooltip('Remove template Test template'));
      await _tap(t, 'Delete template');
      expect(clinic.deleted, ['consultation-tools/t']);
      await _tap(t, 'Tools');
      await _tap(t, 'Follow-up');
      await _type(t, _field('DD/MM/YYYY').last, '31022028');
      await _tap(t, 'Save visit');
      expect(clinic.saved, isNull);
      await _type(
        t,
        _field('DD/MM/YYYY').last,
        date(today(3)).replaceAll('/', ''),
      );
      await _press(t, find.byType(Checkbox));
      await _tap(t, 'Payment details');
      await _type(t, _field('Amount in rupees'), '125');
      await _type(t, _field('Leave blank if unknown'), '126');
      await _tap(t, 'Save visit');
      expect(
        find.text('Amount paid cannot exceed the total charge.'),
        findsOneWidget,
      );
      await _type(t, _field('Leave blank if unknown'), '124.50');
      await _tap(t, 'Save visit');
      expect(find.text('Select a payment method.'), findsOneWidget);
      await _tap(t, 'Choose method');
      await _press(t, find.text('UPI').last);
      await _tap(t, 'Reports');
      await _tap(t, 'Upload files');
      expect(_field('Lab 2'), findsOneWidget);
      await _tap(t, 'Upload files');
      expect(
        find.text('Choose up to 3 reports per save, 5 MB combined.'),
        findsOneWidget,
      );
      await _type(t, _field('Lab 2'), 'LAB');
      await _tap(t, 'Save visit');
      expect(find.text('Give each report a different name.'), findsOneWidget);
      await _type(t, _field('Lab 2'), 'Second result');
      await _tap(t, 'Save visit');
      expect(find.text('Open'), findsOneWidget);
      expect(clinic.requests.last, 'patients/p/visits');
      expect(clinic.reminder, today(3));
      final data = clinic.saved!;
      expect(data['complaint'], 'Sample reason');
      expect(data['treatment'], 'Previous treatment\nRepeat treatment');
      expect(data['paymentMethod'], 'UPI');
      expect(data['amountPaid'], '124.50');
      expect(data['followUp'], today(3));
      expect(data['attachments'][1]['name'], 'Second result.pdf');
      expect(
        data['attachments'][1]['data'],
        startsWith('data:application/pdf;base64,'),
      );
      expect(data['draftVersion'], clinic.draft['version']);
      expect(clinic.draft['fields'].containsKey('attachments'), isFalse);
    });
  }

  testWidgets(
    'Versioned autosave orders writes and restores the latest changes',
    (t) async {
      clinic.pause = Completer();
      await _show(t);
      await _type(t, _field('Symptoms or follow-up reason'), 'First reason');
      await t.pump(const Duration(milliseconds: 500));
      expect(clinic.drafts.single['version'], 0);
      await _type(t, _field('Symptoms or follow-up reason'), 'Second reason');
      await t.pump(const Duration(milliseconds: 500));
      expect(clinic.drafts, hasLength(1));
      clinic.pause!.complete();
      await t.pumpAndSettle();
      expect(clinic.drafts.last['version'], 1);
      expect(find.text('Draft saved'), findsOneWidget);
      await _tap(t, 'Save & close');
      await _tap(t, 'Open');
      expect(find.text('Draft restored'), findsOneWidget);
      expect(find.text('Second reason'), findsOneWidget);
      await _press(t, find.byTooltip('More visit actions'));
      await _tap(t, 'Discard draft');
      await _tap(t, 'Confirm discard');
      expect(clinic.deleted, ['patients/p/draft?version=2']);
      expect(find.text('Open'), findsOneWidget);
    },
  );
  testWidgets('A stale draft cannot overwrite a later correction', (t) async {
    clinic.draft = {
      'version': 4,
      'visitId': 'v',
      'fields': {..._visit(), 'version': 2, 'complaint': 'Stale reason'},
    };
    await _show(t, width: 320, edit: _visit());
    expect(find.text('Another draft exists'), findsOneWidget);
    expect(find.text('Save correction'), findsNothing);
    await _tap(t, 'Keep draft');
    expect(clinic.deleted, isEmpty);
    await _tap(t, 'Open');
    await _tap(t, 'Discard draft');
    await _tap(t, 'Confirm discard');
    expect(clinic.deleted, ['patients/p/draft?version=4']);
    await _type(t, _field('Symptoms or follow-up reason'), 'Updated reason');
    await _tap(t, 'Save correction');
    expect(clinic.requests, ['patients/p/visits/v']);
    expect(clinic.saved!['version'], 3);
    expect(clinic.saved!['complaint'], 'Updated reason');
    expect(clinic.saved!['diagnosis'], 'Existing finding');
    expect(clinic.saved!['attachments'], isEmpty);
  });
  testWidgets(
    'Dictate while a different field transcribes, drop cancelled text',
    (t) async {
      _preferLive = false;
      await _show(t, width: 320);
      await _voice(t, 'Dictate Reason for visit');
      expect(find.text('Listening'), findsOneWidget);
      await _voice(t, 'Stop recording Reason for visit');
      expect(find.text('Transcribing…'), findsOneWidget);
      await _voice(t, 'Dictate Treatment and medicines');
      await _voice(t, 'Stop recording Treatment and medicines');
      expect(find.text('Waiting to transcribe…'), findsOneWidget);
      expect(clinic.audio, ['en']);
      clinic.transcriptions.first.complete('Spoken entry');
      await t.pump();
      await t.pump();
      expect(find.text('Spoken entry'), findsOneWidget);
      expect(clinic.audio, ['en', 'en']);
      await _voice(t, 'Discard dictation Treatment and medicines');
      clinic.transcriptions.last.complete('Unwanted result');
      await t.pumpAndSettle();
      expect(find.text('Unwanted result'), findsNothing);
      await _tap(t, 'Save visit');
      expect(clinic.saved!['complaint'], 'Spoken entry');
      expect(clinic.saved!['treatment'], '');
    },
  );

  testWidgets(
    'TinyASR preview stays out of drafts and final words append once to the latest edit',
    (t) async {
      _liveAvailable = true;
      await _show(t, width: 320);
      expect(
        find.textContaining('TinyASR transcribes on this phone'),
        findsOneWidget,
      );
      await _voice(t, 'Dictate Reason for visit');
      expect(
        _calls.firstWhere((c) => c.method == 'liveStart').arguments['language'],
        'en-IN',
      );
      final id = _liveSession;
      await _speech(t, id, 'partial', 'uncertain');
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('uncertain'), findsOneWidget);
      expect(clinic.drafts, isEmpty);
      await _type(t, _field('Symptoms or follow-up reason'), 'typed');
      await _voice(t, 'Stop recording Reason for visit');
      expect(_calls.last.method, 'liveStop');
      await _speech(t, id, 'final', 'spoken');
      await _speech(t, id, 'final', 'duplicate');
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('typed spoken'), findsOneWidget);
      expect(find.text('uncertain'), findsNothing);
      expect(clinic.drafts.last['fields']['complaint'], 'typed spoken');
      expect(clinic.audio, isEmpty);
      expect(_calls.any((c) => c.method == 'start'), isFalse);
    },
  );

  testWidgets(
    'Hindi TinyASR handles cancellation, stale callbacks and automatic end of speech',
    (t) async {
      _liveAvailable = true;
      await _show(t);
      await _tap(t, 'English (IN)');
      await _press(t, find.text('हिन्दी').last);
      await _voice(t, 'Dictate Reason for visit');
      final old = _liveSession;
      expect(
        _calls.firstWhere((c) => c.method == 'liveStart').arguments['language'],
        'hi-IN',
      );
      await _speech(t, old, 'partial', 'discard this');
      await _voice(t, 'Discard dictation Reason for visit');
      expect(_calls.last.method, 'liveCancel');
      await _voice(t, 'Dictate Treatment and medicines');
      final id = _liveSession;
      await _speech(t, old, 'final', 'wrong field');
      await _speech(t, id, 'end');
      await _speech(t, id, 'final', 'नमस्ते');
      await t.pump(const Duration(milliseconds: 600));
      expect(clinic.drafts.single['fields']['complaint'], '');
      expect(clinic.drafts.single['fields']['treatment'], 'नमस्ते');
      expect(clinic.audio, isEmpty);
    },
  );

  testWidgets(
    'TinyASR timeout and errors without PCM never upload or save a partial transcript',
    (t) async {
      _liveAvailable = true;
      await _show(t);
      await _voice(t, 'Dictate Reason for visit');
      final old = _liveSession;
      await _speech(t, old, 'partial', 'temporary');
      await _voice(t, 'Stop recording Reason for visit');
      await t.pump(const Duration(seconds: 21));
      expect(find.textContaining('TinyASR timed out.'), findsOneWidget);
      await _voice(t, 'Dictate Reason for visit');
      await _speech(t, old, 'final', 'late');
      await _speech(t, _liveSession, 'error', 'No speech detected.');
      expect(find.textContaining('Try again in Clinic mode.'), findsOneWidget);
      expect(_calls.any((c) => c.method == 'start'), isFalse);
      expect(clinic.drafts, isEmpty);
      expect(clinic.audio, isEmpty);
    },
  );

  testWidgets(
    'TinyASR failure keeps the clip local until the doctor chooses Clinic',
    (t) async {
      _liveAvailable = true;
      await _show(t, width: 320);
      await _voice(t, 'Dictate Reason for visit');
      final id = _liveSession;
      await _speech(t, id, 'partial', 'unfinished');
      await _voice(t, 'Stop recording Reason for visit');
      final pcm = Uint8List(16000)..[5] = 161;
      await _speech(t, id, 'error', 'Could not finish.', pcm);
      await _speech(t, id, 'final', 'too late');
      expect(find.text('unfinished'), findsNothing);
      expect(find.text('too late'), findsNothing);
      expect(find.textContaining('expires in 60 seconds'), findsOneWidget);
      expect(clinic.audio, isEmpty);
      expect(clinic.drafts, isEmpty);
      await _type(t, _field('Symptoms or follow-up reason'), 'typed');
      await _tap(t, 'English (IN)');
      await _press(t, find.text('हिन्दी').last);
      // A second local recording can continue while the first clip is offered.
      await _voice(t, 'Dictate Treatment and medicines');
      await _speech(t, _liveSession, 'final', 'दवा');
      expect(clinic.audio, isEmpty);
      final use = find.text('Use Clinic');
      await t.ensureVisible(use);
      await t.pump();
      await t.tap(use);
      await t.pump();
      expect(clinic.audio, ['en']);
      expect(clinic.clips.single, orderedEquals(pcm));
      expect(find.text('Use Clinic'), findsNothing);
      clinic.transcriptions.single.complete('recovered');
      await t.pumpAndSettle();
      expect(find.text('typed recovered'), findsOneWidget);
      expect(find.text('दवा'), findsOneWidget);
      await _tap(t, 'Save visit');
      expect(clinic.saved!['complaint'], 'typed recovered');
      expect(clinic.saved!['treatment'], 'दवा');
    },
  );

  testWidgets(
    'An empty result can be discarded and a timeout offer expires without upload',
    (t) async {
      _liveAvailable = true;
      _liveBackup = Uint8List(32000);
      await _show(t);
      await _voice(t, 'Dictate Reason for visit');
      await _voice(t, 'Stop recording Reason for visit');
      await _speech(t, _liveSession, 'final', ' ');
      expect(find.text('Use Clinic'), findsOneWidget);
      await _tap(t, 'Discard');
      expect(find.text('Use Clinic'), findsNothing);
      await _voice(t, 'Dictate Reason for visit');
      await _voice(t, 'Stop recording Reason for visit');
      await t.pump(const Duration(seconds: 21));
      expect(find.textContaining('TinyASR timed out'), findsOneWidget);
      expect(find.text('Use Clinic'), findsOneWidget);
      await t.pump(const Duration(seconds: 61));
      expect(find.text('Use Clinic'), findsNothing);
      expect(find.textContaining('discarded after one minute'), findsOneWidget);
      expect(clinic.audio, isEmpty);
      expect(clinic.drafts, isEmpty);
    },
  );

  testWidgets('Missing TinyASR or mode preference never silently sends audio', (
    t,
  ) async {
    _preferenceFailure = true;
    await _show(t);
    await _voice(t, 'Dictate Treatment and medicines');
    expect(find.textContaining('TinyASR unavailable.'), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);
    await _voice(t, 'Stop recording Treatment and medicines');
    expect(find.text('Use Clinic'), findsOneWidget);
    expect(clinic.audio, isEmpty);
    await _tap(t, 'Discard');
    expect(clinic.audio, isEmpty);
  });

  testWidgets('Auto and explicit Clinic bypass TinyASR', (t) async {
    _liveAvailable = true;
    await _show(t);
    await _tap(t, 'English (IN)');
    await _press(t, find.text('Auto').last);
    await _voice(t, 'Dictate Reason for visit');
    await _voice(t, 'Stop recording Reason for visit');
    clinic.transcriptions.single.complete('Auto entry');
    await t.pumpAndSettle();
    await _tap(t, 'Auto');
    await _press(t, find.text('English (IN)').last);
    await _tap(t, 'Clinic');
    expect(_preferLive, isFalse);
    await _voice(t, 'Dictate Treatment and medicines');
    await _voice(t, 'Stop recording Treatment and medicines');
    clinic.transcriptions.last.complete('Clinic entry');
    await t.pumpAndSettle();
    expect(clinic.audio, ['auto', 'en']);
    expect(_calls.any((c) => c.method == 'liveStart'), isFalse);
  });
  testWidgets('A saved Clinic choice keeps TinyASR off on the next visit', (
    t,
  ) async {
    _preferLive = false;
    _liveAvailable = true;
    await _show(t);
    await _voice(t, 'Dictate Reason for visit');
    expect(_calls.any((c) => c.method == 'liveStart'), isFalse);
    await _voice(t, 'Stop recording Reason for visit');
    clinic.transcriptions.single.complete('Clinic entry');
    await t.pumpAndSettle();
    expect(clinic.audio, ['en']);
  });
  testWidgets(
    'Conversation uses TinyASR, requires review and shares only a saved prescription',
    (t) async {
      _liveAvailable = true;
      await _show(t, width: 320);
      await _tap(t, 'Record conversation');
      await _tap(t, 'Start recording');
      await _tap(t, 'Cancel');
      expect(_calls.any((c) => c.method == 'liveStart'), isFalse);
      await _tap(t, 'Start recording');
      await _tap(t, 'Agree and record');
      final id = _liveSession;
      expect(id, isNegative);
      final args = _calls.lastWhere((c) => c.method == 'liveStart').arguments;
      expect(args['conversation'], true);
      expect(args['language'], 'en-IN');
      await _speech(t, id, 'ready');
      await _speech(t, id, 'partial', 'Patient complaint');
      await _speech(t, id, 'partial', 'Private speech');
      expect(find.text('Patient complaint'), findsNothing);
      expect(clinic.drafts, isEmpty);
      await _press(t, find.textContaining('Stop recording'));
      await _speech(t, id, 'end');
      await _speech(t, id, 'final', 'Private speech\nTest medicine');
      expect(clinic.audio, isEmpty);
      expect(clinic.conversations, isEmpty);
      expect(clinic.drafts, isEmpty);
      const reviewed =
          'Patient: corrected private speech\nDoctor: Test medicine';
      await _type(
        t,
        _field('Record, type or paste the conversation'),
        reviewed,
      );
      expect(find.byKey(const ValueKey('gemini-consent')), findsNothing);
      await _tap(t, 'Generate report');
      expect(clinic.conversations.single, {
        'transcript': reviewed,
        'consent': true,
      });
      expect(find.text('Consultation report'), findsOneWidget);
      expect(find.text('Draft from Niva clinic server'), findsOneWidget);
      expect(find.text('Demo clinic'), findsOneWidget);
      expect(find.textContaining(date(today())), findsOneWidget);
      await _tap(t, 'Compare with transcript');
      expect(find.text(reviewed), findsOneWidget);
      await _tap(t, 'Compare with transcript');
      expect(find.textContaining('Check the instruction'), findsOneWidget);
      expect(clinic.drafts, isEmpty);
      final apply = find.widgetWithText(FilledButton, 'Apply reviewed fields');
      expect(t.widget<FilledButton>(apply).onPressed, isNull);
      await _press(t, find.byType(Checkbox));
      expect(t.widget<FilledButton>(apply).onPressed, isNotNull);
      await _type(
        t,
        find.byKey(const ValueKey('review-treatment')),
        'Checked medicine',
      );
      expect(t.widget<FilledButton>(apply).onPressed, isNull);
      await _press(t, find.byType(Checkbox));
      await _tap(t, 'Apply reviewed fields');
      await t.pump(const Duration(milliseconds: 550));
      final draft = clinic.drafts.last['fields'];
      expect(draft['complaint'], 'Synthetic concern');
      expect(draft['treatment'], 'Checked medicine');
      expect(draft['notes'], 'Private observation');
      expect(jsonEncode(draft), isNot(contains('private speech')));
      expect(jsonEncode(draft), isNot(contains('Check the instruction')));
      expect(clinic.saved, isNull);
      await _tap(t, 'Save visit');
      expect(find.text('Consultation report ready'), findsOneWidget);
      expect(clinic.saved!['advice'], 'Confirmed advice');
      await _tap(t, 'Download visit report PDF');
      expect(_calls.last.method, 'save');
      expect(_calls.last.arguments['name'], startsWith('Visit-report-'));
      final report = _calls.lastWhere((c) => c.method == 'makePdf').arguments;
      expect(report['title'], 'Demo clinic');
      final lines = (report['lines'] as List).join(' ');
      for (final item in [
        'Consultation report',
        date(today()),
        'Synthetic Patient',
        'NV-1042',
        'Synthetic concern',
        'Checked medicine',
        'Confirmed advice',
        'Doctor’s signature',
      ]) {
        expect(lines, contains(item));
      }
      expect(
        lines,
        isNot(
          matches(
            RegExp(
              'Private observation|private speech|Payment|Test medicine|Check the instruction',
            ),
          ),
        ),
      );
      await _tap(t, 'Download prescription PDF');
      expect(_calls.last.method, 'save');
      final pdf =
          _calls.lastWhere((c) => c.method == 'makePdf').arguments['lines']
              as List;
      expect(pdf, contains('Checked medicine'));
      expect(pdf, contains('Confirmed advice'));
      expect(pdf, isNot(contains('Synthetic concern')));
      expect(pdf, isNot(contains('Private observation')));
      expect(pdf.join(), isNot(contains('private speech')));
      Future<void> share() async {
        // A busy indicator animates behind the confirmation dialog.
        final button = find.text('Share on WhatsApp');
        await t.ensureVisible(button);
        await t.pump();
        await t.tap(button);
        await t.pump();
        await t.pump(const Duration(milliseconds: 350));
      }

      await share();
      await _tap(t, 'Cancel');
      expect(_calls.any((c) => c.method == 'sharePrescription'), isFalse);
      await share();
      await _tap(t, 'Open WhatsApp');
      expect(_calls.last.method, 'sharePrescription');
      expect(_calls.last.arguments['reviewed'], isTrue);
      expect(_calls.last.arguments['bytes'], isA<Uint8List>());
      await _tap(t, 'Done');
    },
  );

  testWidgets('Gemini receives only the reviewed text after specific consent', (
    t,
  ) async {
    clinic.gemini = true;
    await _show(t, width: 320);
    await _tap(t, 'Record conversation');
    final source = _field('Record, type or paste the conversation');
    final consent = find.byKey(const ValueKey('gemini-consent'));
    final generate = find.byKey(const ValueKey('generate-report'));
    bool canGenerate() => t.widget<FilledButton>(generate).onPressed != null;
    expect(canGenerate(), isFalse);
    await _type(t, source, '🩺' * 16001);
    expect(find.textContaining('Shorten the transcript'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(consent).onChanged, isNull);
    await _type(t, source, 'Pending review');
    expect(canGenerate(), isFalse);
    await _press(t, consent);
    expect(canGenerate(), isTrue);
    const reviewed = 'Patient: Headache.\nDoctor: Confirmed advice.';
    await _type(t, source, reviewed);
    expect(canGenerate(), isFalse);
    expect(clinic.conversations, isEmpty);
    await _press(t, consent);
    clinic.waitForReport = Completer<void>();
    await t.ensureVisible(generate);
    await t.pump();
    await t.tap(generate);
    await t.pump();
    expect(find.text('Generating report…'), findsOneWidget);
    expect(canGenerate(), isFalse);
    expect(t.widget<TextField>(source).readOnly, isTrue);
    expect(clinic.conversations.single, {
      'transcript': reviewed,
      'consent': true,
      'geminiConsent': true,
    });
    clinic.waitForReport!.complete();
    await t.pumpAndSettle();
    expect(find.text('Draft from Google Gemini'), findsOneWidget);
    expect(find.text('Test medicine'), findsOneWidget);
    expect(clinic.drafts, isEmpty);
    expect(clinic.saved, isNull);
    expect(clinic.audio, isEmpty);
    await _tap(t, 'Back to transcript');
    expect(canGenerate(), isFalse);
    expect(find.text(reviewed), findsOneWidget);
    expect(clinic.conversations.length, 1);
  });

  testWidgets(
    'Failed or mismatched provider keeps transcript without switching providers',
    (t) async {
      clinic.gemini = true;
      clinic.failedReport = true;
      await _show(t);
      await _tap(t, 'Record conversation');
      await _type(
        t,
        _field('Record, type or paste the conversation'),
        'Retain words',
      );
      final consent = find.byKey(const ValueKey('gemini-consent'));
      await _press(t, consent);
      await _tap(t, 'Generate report');
      expect(find.textContaining('Could not generate'), findsOneWidget);
      expect(find.text('Retain words'), findsOneWidget);
      expect(t.widget<CheckboxListTile>(consent).value, isFalse);
      expect(clinic.conversations.length, 1);
      clinic.failedReport = false;
      clinic.reportResponse = {
        'provider': 'Niva clinic server',
        'complaint': 'Wrong output',
        'medicines': [],
        'advice': '',
        'notes': '',
        'warnings': [],
      };
      await _press(t, consent);
      await _tap(t, 'Generate report');
      expect(find.text('Wrong output'), findsNothing);
      expect(find.text('Retain words'), findsOneWidget);
      expect(clinic.conversations.length, 2);
      clinic.reportResponse!.remove('provider');
      await _press(t, consent);
      await _tap(t, 'Generate report');
      expect(find.text('Wrong output'), findsNothing);
      expect(find.text('Retain words'), findsOneWidget);
      await _tap(t, 'Fill template manually');
      expect(find.text('Manual draft'), findsOneWidget);
      expect(clinic.drafts, isEmpty);
      expect(clinic.conversations.length, 3);
    },
  );

  testWidgets('Unknown report services cannot receive a transcript', (t) async {
    clinic.reportConfig = {
      'enabled': true,
      'provider': 'Another service',
      'external': false,
    };
    await _show(t);
    await _tap(t, 'Record conversation');
    await _type(
      t,
      _field('Record, type or paste the conversation'),
      'Keep my transcript',
    );
    expect(find.text('Generate report'), findsNothing);
    clinic.reportConfig = {'enabled': true, 'provider': 'Gemini'};
    await _tap(t, 'Check again');
    expect(find.text('Generate report'), findsNothing);
    clinic.reportConfig = {
      'enabled': true,
      'provider': 'Niva clinic server',
      'external': false,
    };
    await _tap(t, 'Check again');
    expect(find.text('Generate report'), findsOneWidget);
    expect(clinic.conversations, isEmpty);
    expect(find.text('Keep my transcript'), findsOneWidget);
  });

  testWidgets(
    'Consultation without treatment offers report only, never a blank prescription',
    (t) async {
      await _show(t, width: 320);
      await _tap(t, 'Record conversation');
      await _type(
        t,
        _field('Record, type or paste the conversation'),
        'Private transcript',
      );
      await _tap(t, 'Fill template manually');
      await _type(
        t,
        find.byKey(const ValueKey('review-complaint')),
        'Follow-up',
      );
      await _press(t, find.byType(Checkbox));
      await _tap(t, 'Apply reviewed fields');
      await _tap(t, 'Save visit');
      expect(find.text('Share on WhatsApp'), findsNothing);
      expect(find.text('Download prescription PDF'), findsNothing);
      await _tap(t, 'Download visit report PDF');
      final report = _calls.lastWhere((c) => c.method == 'makePdf').arguments;
      expect(report['lines'], contains('Follow-up'));
      expect(report['lines'], isNot(contains('Private transcript')));
      expect(report['lines'], isNot(contains('# Treatment and medicines')));
      expect(clinic.conversations, isEmpty);
      await _tap(t, 'Done');
    },
  );

  testWidgets(
    'Interrupted consultation keeps partial words, ignores old results and discards on close',
    (t) async {
      _liveAvailable = true;
      await _show(t, width: 390);
      await _voice(t, 'Dictate Reason for visit');
      await _speech(t, _liveSession, 'ready');
      expect(
        t
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Record conversation'),
            )
            .onPressed,
        isNull,
      );
      await _voice(t, 'Discard dictation Reason for visit');
      await _tap(t, 'Record conversation');
      await _tap(t, 'Start recording');
      await _tap(t, 'Agree and record');
      final id = _liveSession;
      await _speech(t, id, 'ready');
      await _speech(t, id, 'partial', 'First part');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(
        _calls.any((c) => c.method == 'liveStop' && c.arguments['id'] == id),
        isTrue,
      );
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _speech(t, id, 'end');
      await _speech(t, id, 'partial', 'First part retained');
      await _speech(t, id, 'error', 'Recording interrupted');
      expect(find.text('First part retained'), findsOneWidget);
      await _tap(t, 'Continue recording');
      await _tap(t, 'Agree and record');
      final second = _liveSession;
      await _speech(t, id, 'final', 'Old result');
      await _speech(t, second, 'ready');
      await _speech(t, second, 'final', 'Last part');
      expect(find.text('First part retained\nLast part'), findsOneWidget);
      await _press(t, find.byTooltip('Close'));
      await _tap(t, 'Discard');
      expect(clinic.conversations, isEmpty);
      expect(clinic.audio, isEmpty);
      expect(clinic.drafts, isEmpty);
    },
  );

  testWidgets(
    'Manual template works offline, preserves existing fields and corrects long input',
    (t) async {
      clinic.available = false;
      await _show(t, width: 320);
      await _type(t, _field('Symptoms or follow-up reason'), 'Keep this');
      await _tap(t, 'Record conversation');
      await _tap(t, 'Start recording');
      await _tap(t, 'Agree and record');
      expect(find.textContaining('TinyASR unavailable'), findsWidgets);
      final source = _field('Record, type or paste the conversation');
      await _type(t, source, 'a' * 32001);
      expect(find.textContaining('Shorten the transcript'), findsOneWidget);
      await _type(t, source, 'Doctor confirmed directions');
      expect(find.text('Generate report'), findsNothing);
      await _tap(t, 'Fill template manually');
      expect(find.text('Keep this'), findsOneWidget);
      await _type(
        t,
        find.byKey(const ValueKey('review-treatment')),
        'Verified entry',
      );
      await _press(t, find.byType(Checkbox));
      await _tap(t, 'Apply reviewed fields');
      await _tap(t, 'Save visit');
      expect(clinic.saved!['complaint'], 'Keep this');
      expect(clinic.saved!['treatment'], 'Verified entry');
      expect(clinic.conversations, isEmpty);
      expect(clinic.audio, isEmpty);
      await _tap(t, 'Done');
    },
  );
  testWidgets('History, revisions, PDF privacy, print and deletion actions', (
    t,
  ) async {
    bool deleted = false, edited = false;
    await _show(
      t,
      width: 320,
      child: VisitCard(
        patient: _person,
        visit: _visit(),
        first: true,
        onEdit: () => edited = true,
        onDelete: () => deleted = true,
      ),
    );
    expect(find.text('₹450.00 · Part paid'), findsOneWidget);
    expect(find.text('₹149.50'), findsOneWidget);
    await _tap(t, 'Edit visit');
    expect(edited, isTrue);
    await _tap(t, 'Prescription PDF');
    expect(_calls.last.method, 'save');
    expect(_calls.last.arguments['name'], endsWith('-v3.pdf'));
    final prescription = _calls.first.arguments['lines'] as List;
    expect(prescription, contains('Previous treatment'));
    expect(prescription, isNot(contains('Private test note')));
    await _press(t, find.byTooltip('More visit actions'));
    await _tap(t, 'Print summary');
    expect(_calls.last.method, 'printPdf');
    expect(_calls[2].arguments['lines'], contains('Private test note'));
    await _tap(t, 'Download visit report PDF');
    expect(_calls.last.method, 'save');
    final report = _calls.lastWhere((c) => c.method == 'makePdf').arguments;
    final lines = (report['lines'] as List).join(' ');
    for (final item in [
      'Routine review',
      'Previous treatment',
      'Previous advice',
      date(today(2)),
    ]) {
      expect(lines, contains(item));
    }
    expect(
      lines,
      isNot(
        matches(
          RegExp('450|300|UPI|Private test note|Existing finding|Lab report'),
        ),
      ),
    );
    await _press(t, find.byTooltip('More visit actions'));
    await _tap(t, 'Revision history');
    expect(find.textContaining('Older reason'), findsOneWidget);
    await _press(t, find.byTooltip('Close'));
    await _press(t, find.byTooltip('More visit actions'));
    await _tap(t, 'Delete visit');
    expect(deleted, isTrue);
  });
  testWidgets('Gallery paginates, keeps original downloads if previews fail', (
    t,
  ) async {
    await _show(
      t,
      width: 320,
      child: ReportGallery(
        patient: _person,
        visits: [
          for (int i = 0; i < 8; i++)
            {
              ..._visit(),
              'id': 'v$i',
              'attachments': [
                {'name': 'Report $i.pdf', 'id': 'f$i'},
              ],
            },
        ],
      ),
    );
    await _press(t, find.byTooltip('Grid view'));
    expect(find.text('Report 7.pdf'), findsNothing);
    await _press(t, find.byTooltip('Next reports'));
    await _tap(t, 'Report 7.pdf');
    expect(clinic.requests.last, 'patients/p/visits/v7/attachments/f7');
    expect(find.textContaining('Preview unavailable'), findsOneWidget);
    await _tap(t, 'Download');
    expect(_calls.last.arguments['name'], 'Report 7.pdf');
    await _press(t, find.byTooltip('Previous report'));
    expect(clinic.requests.last, 'patients/p/visits/v6/attachments/f6');
    await _press(t, find.byTooltip('Close'));
    await _press(t, find.byTooltip('List view'));
    expect(find.text('Report 0.pdf'), findsOneWidget);
  });
}
