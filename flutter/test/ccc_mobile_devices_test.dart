import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/ccc_home.dart';
import 'package:flutter_hbb/mobile/pages/ccc_mobile_devices.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/ccc_devices_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _localId = '123456789';
const _homeId = '222222222';
const _phoneId = '333333333';

class _Binding extends Fake implements RustdeskImpl {
  String token = 'token';
  List<Map<String, dynamic>> devices = [];
  final queried = <List<String>>[];
  final authorizations = <String>[];

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) {
    if (key == kOptionEnableFlutterHttpOnRust) return 'Y';
    if (key == 'access_token') return token;
    return '';
  }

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
  Future<String> mainGetMyId({dynamic hint}) async => _localId;

  @override
  Future<void> queryOnlines({required List<String> ids, dynamic hint}) async {
    queried.add(ids);
  }

  @override
  Future<void> mainHttpRequest(
      {required String url,
      required String method,
      String? body,
      required String header,
      dynamic hint}) async {
    expectSync(Uri.parse(url).path, '/api/ccc/devices');
    expectSync(method, 'get');
    authorizations.add(jsonDecode(header)['Authorization'].toString());
  }

  @override
  Future<String?> mainGetHttpStatus(
          {required String url, dynamic hint}) async =>
      jsonEncode({
        'body': jsonEncode({'total': devices.length, 'data': devices}),
        'headers': {'content-type': 'application/json; charset=utf-8'},
        'status_code': 200,
      });
}

void main() {
  final binding = _Binding();
  late CccDevicesModel model;
  final connects = <(String, CccConnectKind)>[];
  final sharingOn = ValueNotifier(false);
  final inputOn = ValueNotifier(false);

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  setUp(() {
    model = CccDevicesModel();
    connects.clear();
    sharingOn.value = false;
    inputOn.value = false;
    binding.queried.clear();
    binding.authorizations.clear();
    binding.devices = [
      {
        'id': _homeId,
        'hostname': 'home-pc',
        'username': 'alice',
        'os': 'windows / Windows 10 Pro'
      },
      {'id': _phoneId, 'hostname': 'pixel', 'os': 'android / Android 14'},
      {'id': _localId, 'hostname': 'my-phone', 'os': 'android / Android 15'},
    ];
  });

  Future<void> open(WidgetTester tester) async {
    // A phone in portrait.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      theme: MyTheme.lightTheme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: CccMobileDevices(
            model: model,
            onConnect: (_, device, kind) => connects.add((device.id, kind)),
            sharing: CccSharingControl(
                listenable: Listenable.merge([sharingOn, inputOn]),
                isOn: () => sharingOn.value,
                toggle: () => sharingOn.value = !sharingOn.value,
                inputOn: () => inputOn.value,
                toggleInput: () => inputOn.value = !inputOn.value),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  // The test framework refuses to finish while the model's timers run.
  Future<void> close(WidgetTester tester) async {
    gFFI.userModel.userName.value = '';
    await tester.pump(const Duration(milliseconds: 300));
    model.stop();
  }

  Future<void> logIn(WidgetTester tester) async {
    gFFI.userModel.userName.value = 'alice@example.com';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  testWidgets('signed out, it asks to log in', (tester) async {
    await open(tester);
    expect(find.text('Not logged in'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Log in to see all your devices'), findsOneWidget);
    expect(find.text('My devices'), findsNothing);
    expect(binding.authorizations, isEmpty);
    await close(tester);
  });

  testWidgets('signed in, a tap enters the desktop of a device',
      (tester) async {
    await open(tester);
    await logIn(tester);

    expect(binding.authorizations, ['Bearer token']);
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(find.text('My devices'), findsOneWidget);
    expect(find.text('Log in to see all your devices'), findsNothing);
    // This device leads the list and carries a tag.
    final tops = [_localId, _homeId, _phoneId]
        .map((id) => tester
            .getTopLeft(find.byKey(ValueKey('ccc-mobile-device-$id')))
            .dy)
        .toList();
    expect(tops[0] < tops[1] && tops[1] < tops[2], isTrue);
    expect(find.text('This device'), findsOneWidget);
    expect(find.textContaining('Offline'), findsNWidgets(3));
    expect(find.text('Devices of your account connect without a password'),
        findsOneWidget);

    model.applyOnlineEvent({'onlines': _homeId, 'offlines': ''});
    await tester.pump();
    expect(find.textContaining('Online'), findsOneWidget);
    expect(find.textContaining('Offline'), findsNWidgets(2));

    await tester.tap(find.text('home-pc'));
    expect(connects, [(_homeId, CccConnectKind.desktop)]);

    // This device carries the switch that lets the others control it.
    expect(find.text('Allow remote control of this device'), findsOneWidget);
    Switch sw() =>
        tester.widget(find.byKey(const ValueKey('ccc-mobile-sharing')));
    expect(sw().value, isFalse);
    // Touch input is offered once the screen is shared, not before.
    expect(find.byKey(const ValueKey('ccc-mobile-input')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ccc-mobile-sharing')));
    await tester.pump();
    expect(sharingOn.value, isTrue);
    expect(sw().value, isTrue);

    expect(find.text('Let the remote side tap and type (accessibility permission)'), findsOneWidget);
    Switch input() =>
        tester.widget(find.byKey(const ValueKey('ccc-mobile-input')));
    expect(input().value, isFalse);
    await tester.tap(find.byKey(const ValueKey('ccc-mobile-input')));
    await tester.pump();
    expect(inputOn.value, isTrue);
    expect(input().value, isTrue);

    // This device cannot be entered and has no menu.
    await tester.tap(find.text('my-phone'));
    expect(connects.length, 1);
    expect(find.byKey(const ValueKey('ccc-mobile-more-$_localId')),
        findsNothing);
    await close(tester);
  });

  testWidgets('the menu offers the other ways to connect', (tester) async {
    await open(tester);
    await logIn(tester);

    await tester.tap(find.byKey(const ValueKey('ccc-mobile-more-$_homeId')));
    await tester.pumpAndSettle();
    expect(find.text('Enter desktop'), findsOneWidget);
    expect(find.text('Transfer file'), findsOneWidget);
    expect(find.text('Terminal'), findsOneWidget);
    expect(find.textContaining('Windows 10 Pro'), findsOneWidget);
    await tester.tap(find.text('Transfer file'));
    await tester.pumpAndSettle();
    expect(connects, [(_homeId, CccConnectKind.fileTransfer)]);
    expect(find.text('Enter desktop'), findsNothing);

    // A phone has no terminal.
    await tester.tap(find.byKey(const ValueKey('ccc-mobile-more-$_phoneId')));
    await tester.pumpAndSettle();
    expect(find.text('Enter desktop'), findsOneWidget);
    expect(find.text('Terminal'), findsNothing);
    await tester.tap(find.text('Enter desktop'));
    await tester.pumpAndSettle();
    expect(connects.last, (_phoneId, CccConnectKind.desktop));
    await close(tester);
  });

  testWidgets('alone on the account, it says how to add devices',
      (tester) async {
    binding.devices.removeWhere((d) => d['id'] != _localId);
    await open(tester);
    await logIn(tester);
    expect(find.text('my-phone'), findsOneWidget);
    expect(
        find.text(
            'Install the app on your other devices and log in with the same account'),
        findsOneWidget);
    expect(find.text('Devices of your account connect without a password'),
        findsNothing);

    // Signing out empties the list again.
    gFFI.userModel.userName.value = '';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('my-phone'), findsNothing);
    expect(find.text('Log in to see all your devices'), findsOneWidget);
    await close(tester);
  });
}
