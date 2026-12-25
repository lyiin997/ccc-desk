import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/generated_bridge.dart' show RustdeskImpl;
import 'package:flutter_hbb/mobile/widgets/ccc_update_banner.dart';
import 'package:flutter_hbb/models/ccc_update.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _good = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _apk = 'the new apk';

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';
}

class _Host extends CccUpdateHost {
  _Host(this.dir);

  final Directory dir;
  int mine = 100;
  bool metered = false;
  String abi = 'arm64-v8a';
  String installAnswer = '';
  final installed = <String>[];
  final opened = <Uri>[];

  @override
  Future<CccBuild> build() async =>
      CccBuild(number: mine, version: '1.5.5', time: '2026-12-25 15:25');

  @override
  Future<String> apiServer() async => 'https://rd.example.com/';

  @override
  Future<CccDevice> device() async => CccDevice(abi: abi, metered: metered);

  @override
  Future<Directory> folder() async => dir;

  /// Stands in for SHA-256: only the expected content has the expected sum.
  @override
  Future<String> sha256(String path) async =>
      await File(path).readAsString() == _apk ? _good : 'b' * 64;

  @override
  Future<String> install(String path) async {
    installed.add(path);
    return installAnswer;
  }

  @override
  Future<void> openInBrowser(Uri url) async => opened.add(url);
}

/// A server that has build [build]; counts what it was asked for.
class _Server {
  int build = 101;
  String body = _apk;
  int size = _apk.length;
  int manifestStatus = 200;
  bool down = false;
  final asked = <String>[];

  http.Client get client => MockClient((request) async {
        asked.add(request.url.toString());
        if (down) throw const SocketException('no network');
        if (request.url.path.endsWith('.json')) {
          if (manifestStatus != 200) return http.Response('', manifestStatus);
          return http.Response(
              jsonEncode({
                'build': build,
                'version': '1.5.5',
                'time': '2026-12-26 09:00',
                'file': 'CCC-$build-arm64-v8a.apk',
                'size': size,
                'sha256': _good.toUpperCase(),
              }),
              200);
        }
        return http.Response(body, 200);
      });
}

void main() {
  late Directory dir;
  late _Host host;
  late _Server server;
  late CccUpdater updater;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ccc-update-test');
    host = _Host(Directory('${dir.path}/ccc-update'));
    server = _Server();
    updater = CccUpdater(host: host, client: server.client);
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  group('what the files say', () {
    test('the build of this apk', () {
      final b = CccBuild.parse(
          '{"build": 515432, "version": "1.5.5", "time": "2026-12-25 15:25"}');
      expect(b.number, 515432);
      expect(b.label, '1.5.5 · 2026-12-25 15:25');
      expect(CccBuild.parse('').number, 0);
      expect(CccBuild.parse('[1]').number, 0);
      expect(CccBuild.parse('{"build": "7"}').number, 7);
    });

    test('where the server tells about the latest apk', () {
      expect(cccReleaseUri('https://rd.example.com', 'arm64-v8a').toString(),
          'https://rd.example.com/upload/ccc-app/android/arm64-v8a.json');
      expect(cccReleaseUri('http://10.0.2.2:21114/', 'x86_64').toString(),
          'http://10.0.2.2:21114/upload/ccc-app/android/x86_64.json');
      expect(cccReleaseUri('', 'x86_64'), isNull);
      expect(cccReleaseUri('https://rd.example.com', ''), isNull);
      expect(cccReleaseUri('https://rd.example.com', '../x'), isNull);
      expect(cccReleaseUri('ftp://rd.example.com', 'x86_64'), isNull);
    });

    test('the latest apk', () {
      final from =
          Uri.parse('https://rd.example.com/upload/ccc-app/android/a.json');
      final r = cccParseRelease(
          jsonEncode({
            'build': 9,
            'version': '1.5.5',
            'time': 't',
            'file': 'CCC-9.apk',
            'size': 60 * 1024 * 1024,
            'sha256': _good,
          }),
          from)!;
      expect(r.url.toString(),
          'https://rd.example.com/upload/ccc-app/android/CCC-9.apk');
      expect(r.sizeLabel, '60 MB');
      expect(r.label, '1.5.5 · t');
      // without a checksum the download could not be checked
      expect(cccParseRelease('{"build": 9, "file": "a.apk"}', from), isNull);
      expect(
          cccParseRelease(
              '{"build": 9, "file": "a.apk", "sha256": "abc"}', from),
          isNull);
      expect(cccParseRelease('{"file": "a.apk", "sha256": "$_good"}', from),
          isNull);
      expect(cccParseRelease('not json', from), isNull);
      expect(
          cccParseRelease(
              '{"build": 9, "file": "file:///x.apk", "sha256": "$_good"}',
              from),
          isNull);
    });
  });

  group('the updater', () {
    test('downloads a newer apk and hands it to the installer', () async {
      expect(await updater.check(), CccCheckResult.newer);
      expect(updater.phase.value, CccUpdatePhase.ready);
      expect(updater.progress.value, 1.0);
      final file = File('${host.dir.path}/CCC-101.apk');
      expect(await file.readAsString(), _apk);
      expect(server.asked, [
        'https://rd.example.com/upload/ccc-app/android/arm64-v8a.json',
        'https://rd.example.com/upload/ccc-app/android/CCC-101-arm64-v8a.apk',
      ]);

      await updater.install();
      expect(host.installed, [file.path]);
      expect(host.opened, isEmpty);
    });

    test('does nothing when the server has the same build', () async {
      server.build = 100;
      expect(await updater.check(), CccCheckResult.upToDate);
      expect(updater.phase.value, CccUpdatePhase.idle);
      expect(updater.release.value, isNull);
      expect(server.asked.length, 1);
    });

    test('never goes back to an older build', () async {
      server.build = 99;
      expect(await updater.check(), CccCheckResult.upToDate);
      expect(server.asked.length, 1);
    });

    test('an apk that was not built for release does not ask', () async {
      host.mine = 0;
      expect(await updater.check(), CccCheckResult.notReleased);
      expect(server.asked, isEmpty);
    });

    test('nothing published for this kind of phone', () async {
      server.manifestStatus = 404;
      expect(await updater.check(), CccCheckResult.upToDate);
      expect(updater.phase.value, CccUpdatePhase.idle);
    });

    test('on mobile data it asks before downloading', () async {
      host.metered = true;
      expect(await updater.check(), CccCheckResult.newer);
      expect(updater.phase.value, CccUpdatePhase.available);
      expect(server.asked.length, 1);

      await updater.download();
      expect(updater.phase.value, CccUpdatePhase.ready);
    });

    test('a download that does not match its checksum is thrown away',
        () async {
      server.body = 'something else';
      server.size = server.body.length;
      await updater.check();
      expect(updater.phase.value, CccUpdatePhase.failed);
      expect(await host.dir.list().toList(), isEmpty);
      await updater.install();
      expect(host.installed, isEmpty);

      // "Retry", once the server is right again
      server.body = _apk;
      server.size = _apk.length;
      await updater.download();
      expect(updater.phase.value, CccUpdatePhase.ready);
    });

    test('a download of the wrong size is thrown away', () async {
      server.size = _apk.length + 1;
      await updater.check();
      expect(updater.phase.value, CccUpdatePhase.failed);
    });

    test('without network nothing changes', () async {
      await updater.check();
      expect(updater.phase.value, CccUpdatePhase.ready);
      server.down = true;
      expect(await updater.check(), CccCheckResult.failed);
      expect(updater.phase.value, CccUpdatePhase.ready);
    });

    test('a download from an earlier run is used again', () async {
      await updater.check();
      final again = CccUpdater(host: host, client: server.client);
      server.asked.clear();
      await again.check();
      expect(again.phase.value, CccUpdatePhase.ready);
      expect(server.asked.length, 1);
    });

    test('once up to date, the downloaded apk is removed', () async {
      await updater.check();
      expect((await host.dir.list().toList()).length, 1);
      host.mine = 101;
      await updater.check();
      expect(updater.phase.value, CccUpdatePhase.idle);
      expect(await host.dir.list().toList(), isEmpty);
    });

    test('an older download makes room for a newer one', () async {
      await updater.check();
      server.build = 102;
      await updater.check();
      final names = (await host.dir.list().toList())
          .map((f) => f.uri.pathSegments.last)
          .toList();
      expect(names, ['CCC-102.apk']);
    });

    test('without an installer the apk opens in the browser', () async {
      await updater.check();
      host.installAnswer = 'needs Android 7';
      await updater.install();
      expect(host.opened.single.path,
          '/upload/ccc-app/android/CCC-101-arm64-v8a.apk');
    });
  });

  group('what the user sees', () {
    setUpAll(() async {
      isTest = true;
      platformFFI.setBindingForTesting(_Binding());
    });

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Column(children: [
              CccUpdateBanner(updater: updater),
              const Expanded(child: Text('the page')),
            ]),
          ),
        ));

    final release = CccRelease(
      build: 101,
      version: '1.5.5',
      time: '2026-12-26 09:00',
      url: Uri.parse('https://rd.example.com/a.apk'),
      size: 60 * 1024 * 1024,
      sha256: _good,
    );

    testWidgets('nothing while there is nothing to tell', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('ccc-update-banner')), findsNothing);
      expect(find.text('the page'), findsOneWidget);
    });

    testWidgets('on mobile data: a strip with "Download"', (tester) async {
      await pump(tester);
      updater.release.value = release;
      updater.phase.value = CccUpdatePhase.available;
      await tester.pump();
      expect(find.text('New version available · 60 MB'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('while downloading: how far it is', (tester) async {
      await pump(tester);
      updater.release.value = release;
      updater.progress.value = 0.37;
      updater.phase.value = CccUpdatePhase.downloading;
      await tester.pump();
      expect(find.text('Downloading the new version 37%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byKey(const ValueKey('ccc-update-action')), findsNothing);
    });

    testWidgets('when ready: asks once, "Later" leaves the strip',
        (tester) async {
      await pump(tester);
      updater.release.value = release;
      updater.phase.value = CccUpdatePhase.ready;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('1.5.5 · 2026-12-26 09:00'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ccc-update-later')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('ccc-update-banner')), findsOneWidget);
      expect(find.text('Install'), findsOneWidget);
      expect(host.installed, isEmpty);

      // the same build does not ask again
      updater.phase.value = CccUpdatePhase.downloading;
      updater.phase.value = CccUpdatePhase.ready;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a failed download offers "Retry"', (tester) async {
      await pump(tester);
      updater.release.value = release;
      updater.phase.value = CccUpdatePhase.failed;
      await tester.pump();
      expect(find.text('The update could not be downloaded'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('fits a narrow phone', (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester);
      updater.release.value = release;
      updater.phase.value = CccUpdatePhase.available;
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
