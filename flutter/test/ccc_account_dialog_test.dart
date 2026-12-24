import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Request {
  final String path;
  final Map<String, dynamic> body;
  final Map<String, dynamic> headers;
  _Request(this.path, this.body, this.headers);
}

class _Binding extends Fake implements RustdeskImpl {
  final requests = <_Request>[];

  /// Answer per request path: status code and JSON body.
  final answers = <String, MapEntry<int, Map<String, dynamic>>>{};

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      key == kOptionEnableFlutterHttpOnRust ? 'Y' : '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  Future<String> mainGetApiServer({dynamic hint}) async =>
      'https://example.com';

  @override
  Future<String> mainGetMyId({dynamic hint}) async => '123456789';

  @override
  Future<String> mainGetUuid({dynamic hint}) async => 'dXVpZA==';

  @override
  String mainGetLoginDeviceInfo({dynamic hint}) =>
      jsonEncode({'os': 'windows', 'type': 'client', 'name': 'test'});

  @override
  Future<void> mainHttpRequest(
      {required String url,
      required String method,
      String? body,
      required String header,
      dynamic hint}) async {
    final path = Uri.parse(url).path;
    if (path == '/api/login-options') return;
    requests.add(_Request(
        path, jsonDecode(body ?? '{}'), jsonDecode(header)));
  }

  @override
  Future<String?> mainGetHttpStatus(
      {required String url, dynamic hint}) async {
    final path = Uri.parse(url).path;
    final answer = path == '/api/login-options'
        ? const MapEntry(200, <String, dynamic>{})
        : answers[path] ?? const MapEntry(200, {'ok': true});
    return jsonEncode({
      'body': path == '/api/login-options' ? '[]' : jsonEncode(answer.value),
      'headers': {'content-type': 'application/json; charset=utf-8'},
      'status_code': answer.key,
    });
  }
}

void main() {
  final binding = _Binding();

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  setUp(() {
    binding.requests.clear();
    binding.answers.clear();
  });

  Future<void> openRegister(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      // The toast reads its colours from the app theme.
      theme: MyTheme.lightTheme,
      home: const Scaffold(),
    ));
    loginDialog();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'Forgot password'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Register account'));
    await tester.pumpAndSettle();
  }

  // Closes the dialogs and lets the toast and the resend countdown run out;
  // the test framework refuses to finish with timers still pending.
  Future<void> closeAll(WidgetTester tester) async {
    gFFI.dialogManager.dismissAll();
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
  }

  // Login dialog: user name, password. Register dialog: e-mail, code,
  // password, confirmation.
  Finder field(int index) => find.byType(TextField).at(2 + index);
  // Its label turns into a countdown, so it is found by position: it comes
  // before the Cancel button of the same dialog.
  final sendButton = find.byType(OutlinedButton).first;
  final submitButton = find.widgetWithText(ElevatedButton, 'Register account');

  testWidgets('the login dialog opens the register dialog', (tester) async {
    await openRegister(tester);
    expect(find.byType(CustomAlertDialog), findsNWidgets(2));
    expect(find.byType(TextField), findsNWidgets(6));
    expect(find.text('Send code'), findsOneWidget);
    expect(submitButton, findsOneWidget);
    await closeAll(tester);
  });

  testWidgets('a code is only requested for a plausible address',
      (tester) async {
    await openRegister(tester);
    await tester.enterText(field(0), 'not-an-address');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid email address'), findsOneWidget);
    expect(binding.requests, isEmpty);

    await tester.enterText(field(0), ' Alice@Example.com ');
    await tester.tap(find.text('Send code'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(binding.requests.single.path, '/api/ccc/email/code');
    expect(binding.requests.single.body,
        {'email': 'Alice@Example.com', 'scene': 'register'});
    expect(
        find.text('Verification code sent, please check your mailbox'),
        findsOneWidget);
    // The button counts down and cannot be pressed again.
    expect(find.text('Send code'), findsNothing);
    expect(tester.widget<OutlinedButton>(sendButton).onPressed, isNull);
    await tester.pump(const Duration(seconds: 61));
    expect(find.text('Send code'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(sendButton).onPressed, isNotNull);
    await closeAll(tester);
  });

  testWidgets('the form is checked before anything is sent', (tester) async {
    await openRegister(tester);
    await tester.enterText(field(0), 'alice@example.com');
    await tester.enterText(field(1), '123');
    await tester.enterText(field(2), 'short');
    await tester.enterText(field(3), 'different');
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    expect(find.text('Email verification code must be 6 characters.'),
        findsOneWidget);
    expect(find.text('Password must be 8 to 32 characters'), findsOneWidget);
    expect(find.text('The confirmation is not identical.'), findsOneWidget);
    expect(binding.requests, isEmpty);
    await closeAll(tester);
  });

  testWidgets('a refused code is shown at the code field', (tester) async {
    binding.answers['/api/ccc/register'] =
        const MapEntry(400, {'error': 'CODE_WRONG', 'message': '验证码不正确'});
    await openRegister(tester);
    await tester.enterText(field(0), 'alice@example.com');
    await tester.enterText(field(1), '123456');
    await tester.enterText(field(2), 'password-1');
    await tester.enterText(field(3), 'password-1');
    await tester.tap(submitButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('验证码不正确'), findsOneWidget);
    expect(find.byType(CustomAlertDialog), findsNWidgets(2));
    expect(binding.requests.single.body, {
      'email': 'alice@example.com',
      'code': '123456',
      'password': 'password-1'
    });
    await closeAll(tester);
  });

  testWidgets('after registering, the login dialog signs in', (tester) async {
    // Stop the flow at the login request; signing in for real needs the models.
    binding.answers['/api/login'] =
        const MapEntry(401, {'error': 'stopped by the test'});
    await openRegister(tester);
    await tester.enterText(field(0), 'Alice@Example.com');
    await tester.enterText(field(1), '123456');
    await tester.enterText(field(2), 'password-1');
    await tester.enterText(field(3), 'password-1');
    await tester.tap(submitButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(binding.requests.map((r) => r.path),
        ['/api/ccc/register', '/api/login']);
    final login = binding.requests.last.body;
    expect(login['username'], 'alice@example.com');
    expect(login['password'], 'password-1');
    expect(login['id'], '123456789');
    // The register dialog is gone, the login dialog shows what the server said.
    expect(find.byType(CustomAlertDialog), findsOneWidget);
    expect(find.text('stopped by the test'), findsOneWidget);
    expect(find.text('Registration successful'), findsOneWidget);
    await closeAll(tester);
  });
}
