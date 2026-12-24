import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/ccc_home.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/ccc_devices_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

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
  test('the reported system names a platform', () {
    expect(cccPlatformOf('windows / Windows 10 Pro'), kPeerPlatformWindows);
    expect(cccPlatformOf('android / Android 14'), kPeerPlatformAndroid);
    expect(cccPlatformOf('macos / Mac OS 14.5'), kPeerPlatformMacOS);
    expect(cccPlatformOf('linux / Ubuntu 22.04'), kPeerPlatformLinux);
    // Android reports a Linux kernel as well.
    expect(cccPlatformOf('Android / linux 5.10'), kPeerPlatformAndroid);
    expect(cccPlatformOf(''), '');
  });

  test('a device entry is read leniently', () {
    expect(CccDevice.fromJson('x'), isNull);
    expect(CccDevice.fromJson({'hostname': 'pc'}), isNull);
    final bare = CccDevice.fromJson({'id': 42})!;
    expect(bare.id, '42');
    expect(bare.name, '42');
    expect(bare.owner, '');
    expect(bare.system, '');

    final full = CccDevice.fromJson({
      'id': _homeId,
      'hostname': 'home-pc',
      'username': 'alice',
      'os': 'windows / Windows 10 Pro',
      'alias': '',
      'last_online_time': 1,
    })!;
    expect(full.name, 'home-pc');
    expect(full.owner, 'alice@home-pc');
    expect(full.system, 'Windows 10 Pro');
    expect(CccDevice.fromJson({'id': '1', 'hostname': 'h', 'alias': 'Den'})!.name,
        'Den');
  });

  test('this device comes first and repeated entries are dropped', () {
    const a = CccDevice(id: 'a');
    const b = CccDevice(id: 'b');
    const c = CccDevice(id: 'c');
    expect(cccOrderDevices([a, b, c, b], 'c').map((d) => d.id), ['c', 'a', 'b']);
    expect(cccOrderDevices([a, b], 'x').map((d) => d.id), ['a', 'b']);
  });

  test('online events only concern the listed devices', () {
    final model = CccDevicesModel();
    model.devices.assignAll(const [CccDevice(id: 'a'), CccDevice(id: 'b')]);
    model.applyOnlineEvent({'onlines': 'a,zzz', 'offlines': 'b'});
    expect(model.onlineIds, {'a'});
    model.applyOnlineEvent({'onlines': 'b', 'offlines': 'a'});
    expect(model.onlineIds, {'b'});
    model.applyOnlineEvent({'onlines': '', 'offlines': ''});
    expect(model.onlineIds, {'b'});
  });

  group('home page', () {
    final binding = _Binding();
    late CccDevicesModel model;
    final connects = <(String, CccConnectKind)>[];
    var settingsOpened = 0;

    setUpAll(() async {
      isTest = true;
      platformFFI.setBindingForTesting(binding);
      await initGlobalFFI();
    });

    setUp(() {
      model = CccDevicesModel();
      connects.clear();
      settingsOpened = 0;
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
        {
          'id': _localId,
          'hostname': 'office-pc',
          'username': 'alice',
          'os': 'windows / Windows 11 Pro'
        },
      ];
    });

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        navigatorKey: globalKey,
        theme: MyTheme.lightTheme,
        home: Scaffold(
          body: CccHome(
            model: model,
            helpCards: const Text('help cards'),
            assistBuilder: (_) => const Text('assist page'),
            onOpenSettings: () => settingsOpened += 1,
            onConnect: (_, device, kind) => connects.add((device.id, kind)),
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
      expect(find.text('Log in to see all your devices'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Login'), findsOneWidget);
      expect(find.text('assist page'), findsOneWidget);
      expect(find.text('help cards'), findsOneWidget);
      expect(binding.authorizations, isEmpty);

      await tester.tap(find.text('Settings'));
      expect(settingsOpened, 1);
      await close(tester);
    });

    testWidgets('until the user picks one, a device that is online is opened',
        (tester) async {
      await open(tester);
      await logIn(tester);
      expect(find.text('home-pc'), findsNWidgets(2));

      // The phone comes online while the first device is off: show the phone.
      model.applyOnlineEvent({'onlines': _phoneId, 'offlines': ''});
      await tester.pump();
      expect(find.text('pixel'), findsNWidgets(2));
      expect(find.text('home-pc'), findsOneWidget);

      // A choice of the user stays, online or not.
      await tester.tap(find.byKey(const ValueKey('ccc-device-$_homeId')));
      await tester.pump();
      expect(find.text('home-pc'), findsNWidgets(2));
      model.applyOnlineEvent({'onlines': _phoneId, 'offlines': ''});
      await tester.pump();
      expect(find.text('home-pc'), findsNWidgets(2));
      await close(tester);
    });

    testWidgets('signed in, it lists the devices and opens the first other one',
        (tester) async {
      await open(tester);
      await logIn(tester);

      expect(binding.authorizations, ['Bearer token']);
      expect(binding.queried.last, [_localId, _homeId, _phoneId]);
      expect(find.text('alice@example.com'), findsOneWidget);
      expect(find.text('Log in to see all your devices'), findsNothing);
      // This device leads the list and carries a tag.
      final tops = [_localId, _homeId, _phoneId]
          .map((id) => tester.getTopLeft(find.byKey(ValueKey('ccc-device-$id'))).dy)
          .toList();
      expect(tops[0] < tops[1] && tops[1] < tops[2], isTrue);
      expect(find.text('This device'), findsOneWidget);

      // The first other device is shown: in the list and as the page title.
      expect(find.text('home-pc'), findsNWidgets(2));
      expect(find.text('assist page'), findsNothing);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('The device is offline'), findsOneWidget);
      expect(find.textContaining('alice@home-pc'), findsOneWidget);
      expect(find.textContaining('Windows 10 Pro'), findsOneWidget);

      model.applyOnlineEvent({'onlines': _homeId, 'offlines': ''});
      await tester.pump();
      expect(find.text('Online'), findsOneWidget);
      expect(find.text('Devices of your account connect without a password'),
          findsOneWidget);

      await tester.tap(find.text('Enter desktop'));
      await tester.tap(find.text('Transfer file'));
      await tester.tap(find.text('Terminal'));
      expect(connects, [
        (_homeId, CccConnectKind.desktop),
        (_homeId, CccConnectKind.fileTransfer),
        (_homeId, CccConnectKind.terminal),
      ]);
      await close(tester);
    });

    testWidgets('a phone offers no terminal, this device offers nothing',
        (tester) async {
      await open(tester);
      await logIn(tester);

      await tester.tap(find.byKey(const ValueKey('ccc-device-$_phoneId')));
      await tester.pump();
      expect(find.text('pixel'), findsNWidgets(2));
      expect(find.text('Enter desktop'), findsOneWidget);
      expect(find.text('Transfer file'), findsOneWidget);
      expect(find.text('Terminal'), findsNothing);
      expect(find.text('TCP tunneling'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('ccc-device-$_localId')));
      await tester.pump();
      expect(find.text('office-pc'), findsNWidgets(2));
      expect(find.text('Enter desktop'), findsNothing);
      expect(find.text('Transfer file'), findsNothing);
      // The tag in the list and the card on the page.
      expect(find.text('This device'), findsNWidgets(2));
      await tester.tap(find.text('This device').last);
      expect(connects, isEmpty);

      await tester.tap(find.text('Connect by ID'));
      await tester.pump();
      expect(find.text('assist page'), findsOneWidget);
      expect(find.text('office-pc'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a choice survives a reload, a vanished device does not',
        (tester) async {
      await open(tester);
      await logIn(tester);
      await tester.tap(find.text('Connect by ID'));
      await tester.pump();

      // The user chose the connect page: a reload must not jump to a device.
      await model.refresh();
      await tester.pump();
      expect(find.text('assist page'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ccc-device-$_phoneId')));
      await tester.pump();
      expect(find.text('pixel'), findsNWidgets(2));
      binding.devices.removeWhere((d) => d['id'] == _phoneId);
      await model.refresh();
      await tester.pump();
      expect(find.text('pixel'), findsNothing);
      expect(find.text('home-pc'), findsNWidgets(2));
      await close(tester);
    });

    testWidgets('alone on the account, it says how to add devices',
        (tester) async {
      binding.devices.removeWhere((d) => d['id'] != _localId);
      await open(tester);
      await logIn(tester);
      expect(find.text('assist page'), findsOneWidget);
      expect(
          find.text(
              'Install the app on your other devices and log in with the same account'),
          findsOneWidget);

      // Signing out empties the list again.
      gFFI.userModel.userName.value = '';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('office-pc'), findsNothing);
      expect(find.text('Log in to see all your devices'), findsOneWidget);
      await close(tester);
    });
  });
}
