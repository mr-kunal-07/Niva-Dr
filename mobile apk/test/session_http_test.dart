import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:niva_clinic/core.dart';

// Flutter's test binding otherwise returns 400 for all requests. Only the
// ephemeral loopback server in this suite may receive a real request.
class _Loopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1') throw StateError('Not a local test');
          return 'DIRECT';
        };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel('in.nivaclinic/bridge');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const credentials = {
    'email': 'doctor@example.test',
    'password': 'synthetic only',
  };
  const token = '0123456789abcdefghijklmnopqrstuvwxyzABCDE-_';
  const cookie = 'niva_session=$token';
  const valid = '$cookie; Max-Age=28800; Path=/; HttpOnly; SameSite=Strict';
  final calls = <(String, String?)>[];
  final writes = <Json>[];
  Json? saved;
  late String origin;
  late String loginCookie;
  late int loginStatus;
  late int sessionStatus;
  late int logoutStatus;

  Future<String> startClinic() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((req) async {
      await req.drain<void>();
      final path = req.uri.path;
      final sent = req.headers.value(HttpHeaders.cookieHeader);
      calls.add((path, sent));
      final res = req.response;
      res.headers.contentType = ContentType.json;
      final user = {'email': credentials['email']};
      switch (path) {
        case '/api/login':
          res.statusCode = loginStatus;
          res.headers.add(HttpHeaders.setCookieHeader, loginCookie);
          res.write(
            jsonEncode(loginStatus == 200 ? user : {'error': 'Denied'}),
          );
        case '/api/session':
          res.statusCode = sessionStatus;
          res.write(
            jsonEncode(sent == cookie ? {'user': user} : {'setup': false}),
          );
        case '/api/logout':
          expect(
            saved,
            isNull,
            reason: 'Forget the cookie before calling logout',
          );
          res.statusCode = logoutStatus;
          res.headers.add(
            HttpHeaders.setCookieHeader,
            'niva_session=; Max-Age=0; Path=/',
          );
          res.write('{"ok":true}');
        default:
          res.statusCode = 401;
          res.write('{"error":"Sign in to continue."}');
      }
      await res.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await subscription.cancel();
    });
    return 'http://127.0.0.1:${server.port}';
  }

  setUp(() async {
    calls.clear();
    writes.clear();
    saved = null;
    origin = await startClinic();
    loginCookie = valid;
    loginStatus = sessionStatus = logoutStatus = 200;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      switch (call.method) {
        case 'writeSession':
          saved = Map<String, dynamic>.from(call.arguments as Map);
          writes.add(saved!);
          return null;
        case 'readSession':
          if (saved?['origin'] != call.arguments['origin'] ||
              (saved?['expiresAt'] ?? 0) <=
                  DateTime.now().millisecondsSinceEpoch) {
            saved = null;
          }
          return saved?['token'];
        case 'clearSession':
          saved = null;
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
  });

  void check(String name, Future<void> Function() run) {
    test(
      name,
      () => HttpOverrides.runZoned(
        run,
        createHttpClient: _Loopback().createHttpClient,
      ),
    );
  }

  Future<Api> reopen() async {
    final client = Api(clinicUrl: '')..origin = origin;
    await client.restoreSession();
    return client;
  }

  Future<Api> login() async {
    final client = await reopen();
    final user = await client.post('login', credentials);
    client.email = user['email'];
    return client;
  }

  Matcher status(int code) =>
      throwsA(isA<ApiError>().having((e) => e.status, 'status', code));

  check('Relaunch verifies the cookie without resending credentials', () async {
    final before = DateTime.now();
    await login();
    final record = writes.single;
    expect(record.keys, unorderedEquals(['origin', 'token', 'expiresAt']));
    expect(record['origin'], origin);
    expect(record['token'], token);
    const ttl = Duration(hours: 8);
    expect(
      record['expiresAt'],
      inInclusiveRange(
        before.add(ttl).millisecondsSinceEpoch,
        DateTime.now().add(ttl).millisecondsSinceEpoch,
      ),
    );
    final launched = await reopen();
    expect(launched.email, isEmpty);
    expect(
      (await launched.get('session'))['user']['email'],
      credentials['email'],
    );
    expect(calls, [('/api/login', null), ('/api/session', cookie)]);
    expect(writes, hasLength(1));
  });

  check('A rejected login cannot save the response cookie', () async {
    loginStatus = 401;
    await expectLater(login(), status(401));
    expect(writes, isEmpty);
    await (await reopen()).get('session');
    expect(calls.last, ('/api/session', null));
  });

  for (final (reason, invalid) in [
    ('malformed', valid.replaceFirst(token, 'short')),
    ('expired', valid.replaceFirst('Max-Age=28800', 'Max-Age=0')),
    ('non-HttpOnly', valid.replaceFirst('; HttpOnly', '')),
  ]) {
    check('Reject $reason login cookies', () async {
      loginCookie = invalid;
      await expectLater(login(), throwsA(isA<ApiError>()));
      expect(writes, isEmpty);
      await (await reopen()).get('session');
      expect(calls.last, ('/api/session', null));
    });
  }

  check('Switching clinic ports does not send the previous cookie', () async {
    final client = await login();
    expect(saved, isNotNull);
    origin = await startClinic();
    client.origin = origin;
    await client.get('session');
    expect(calls.last, ('/api/session', null));
    await (await reopen()).get('session');
    expect(calls.last, ('/api/session', null));
  });

  check(
    'A transient failure keeps the saved login available for retry',
    () async {
      await login();
      sessionStatus = 503;
      await expectLater((await reopen()).get('session'), status(503));
      sessionStatus = 200;
      await (await reopen()).get('session');
      expect(calls.last, ('/api/session', cookie));
    },
  );

  check('Protected request expiry clears memory and storage', () async {
    final client = await login();
    expect(saved, isNotNull);
    await expectLater(client.get('profile'), status(401));
    expect(client.email, isEmpty);
    expect(saved, isNull);
    await (await reopen()).get('session');
    expect(calls.last, ('/api/session', null));
  });

  for (final failure in [false, true]) {
    check(
      'Logout forgets the cookie when server ${failure ? 'fails' : 'succeeds'}',
      () async {
        final client = await login();
        expect(saved, isNotNull);
        if (failure) {
          logoutStatus = 503;
          await expectLater(client.logout(), throwsA(isA<ApiError>()));
        } else {
          await client.logout();
        }
        expect(client.email, isEmpty);
        expect(saved, isNull);
        await client.get('session');
        await (await reopen()).get('session');
        expect(calls, [
          ('/api/login', null),
          ('/api/logout', cookie),
          ('/api/session', null),
          ('/api/session', null),
        ]);
      },
    );
  }
}
