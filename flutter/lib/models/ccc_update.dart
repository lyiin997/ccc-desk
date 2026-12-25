// CCC: the Android app updates itself.
//
// Every apk carries the number of its build (assets/ccc_build.json, written by
// ccc/brand.sh). Our server publishes, next to the account API, which build is
// the latest and where its apk is (ccc/app-update/publish.sh). When that one is
// newer, the app downloads it, checks its SHA-256 and opens the system installer
// on it. Android itself refuses an apk that is not signed like the installed app.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'platform_model.dart';

/// What `assets/ccc_build.json` says about this apk.
class CccBuild {
  /// Grows with every build. 0: not built for release, never updates itself.
  final int number;
  final String version;
  final String time;

  const CccBuild({this.number = 0, this.version = '', this.time = ''});

  static CccBuild parse(String text) {
    try {
      final m = jsonDecode(text);
      if (m is! Map) return const CccBuild();
      return CccBuild(
        number: _int(m['build']),
        version: '${m['version'] ?? ''}',
        time: '${m['time'] ?? ''}',
      );
    } catch (_) {
      return const CccBuild();
    }
  }

  String get label => [version, time].where((s) => s.isNotEmpty).join(' · ');
}

/// What the server says about the latest apk.
class CccRelease {
  final int build;
  final String version;
  final String time;
  final Uri url;
  final int size;
  final String sha256;

  const CccRelease({
    required this.build,
    required this.version,
    required this.time,
    required this.url,
    required this.size,
    required this.sha256,
  });

  String get label => [version, time].where((s) => s.isNotEmpty).join(' · ');

  String get sizeLabel =>
      size <= 0 ? '' : '${(size / (1024 * 1024)).toStringAsFixed(0)} MB';
}

int _int(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

final _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Where the server tells about the latest apk for this kind of phone.
Uri? cccReleaseUri(String apiServer, String abi) {
  final base = apiServer.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(abi)) return null;
  final uri = Uri.tryParse('$base/upload/ccc-app/android/$abi.json');
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return null;
  }
  return uri;
}

/// Null when the answer is not a release that can be checked after download.
CccRelease? cccParseRelease(String body, Uri from) {
  try {
    final m = jsonDecode(body);
    if (m is! Map) return null;
    final build = _int(m['build']);
    final file = '${m['file'] ?? ''}';
    final sha = '${m['sha256'] ?? ''}'.toLowerCase();
    if (build <= 0 || file.isEmpty || !_hex64.hasMatch(sha)) return null;
    final url = from.resolve(file);
    if (!(url.isScheme('https') || url.isScheme('http'))) return null;
    return CccRelease(
      build: build,
      version: '${m['version'] ?? ''}',
      time: '${m['time'] ?? ''}',
      url: url,
      size: _int(m['size']),
      sha256: sha,
    );
  } catch (_) {
    return null;
  }
}

class CccDevice {
  final String abi;

  /// Mobile data or the like: ask before a download of this size.
  final bool metered;

  const CccDevice({required this.abi, this.metered = false});
}

/// What the updater needs from the phone. Replaced in tests.
class CccUpdateHost {
  Future<CccBuild> build() async {
    try {
      return CccBuild.parse(await rootBundle.loadString('assets/ccc_build.json'));
    } catch (_) {
      return const CccBuild();
    }
  }

  Future<String> apiServer() => bind.mainGetApiServer();

  Future<CccDevice> device() async {
    final m = await platformFFI.invokeMethod('ccc_update_device');
    if (m is! Map) return const CccDevice(abi: '');
    return CccDevice(abi: '${m['abi'] ?? ''}', metered: m['metered'] == true);
  }

  Future<Directory> folder() async =>
      Directory('${(await getTemporaryDirectory()).path}/ccc-update');

  Future<String> sha256(String path) async {
    final v = await platformFFI.invokeMethod('ccc_update_sha256', {'path': path});
    return v is String ? v : '';
  }

  /// "" when the system installer was opened.
  Future<String> install(String path) async {
    final v =
        await platformFFI.invokeMethod('ccc_update_install', {'path': path});
    return v is String ? v : 'no answer';
  }

  Future<void> openInBrowser(Uri url) async {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }
}

enum CccUpdatePhase {
  /// Nothing to show: not checked yet, or up to date.
  idle,

  /// A newer apk exists; waiting for the user to start the download.
  available,
  downloading,

  /// Downloaded and checked; waiting for the user to install it.
  ready,
  failed,
}

/// What a check found, for the "Check for updates" row.
enum CccCheckResult { upToDate, newer, failed, notReleased }

class CccUpdater {
  CccUpdater({CccUpdateHost? host, http.Client? client})
      : _host = host ?? CccUpdateHost(),
        _client = client ?? http.Client();

  static final CccUpdater instance = CccUpdater();

  final CccUpdateHost _host;
  final http.Client _client;

  final phase = CccUpdatePhase.idle.obs;

  /// 0..1 while downloading.
  final progress = 0.0.obs;
  final release = Rxn<CccRelease>();

  /// This apk, once known.
  final mine = const CccBuild().obs;

  bool _busy = false;
  bool _started = false;
  DateTime? _checked;
  Timer? _timer;
  File? _file;

  /// Checks soon, then every few hours for as long as the app runs.
  void start() {
    if (_started) return;
    _started = true;
    Timer(const Duration(seconds: 3), check);
    _timer = Timer.periodic(const Duration(hours: 6), (_) => check());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _started = false;
  }

  /// The app came back to the front.
  void onResumed() {
    final last = _checked;
    if (last == null ||
        DateTime.now().difference(last) > const Duration(hours: 1)) {
      check();
    }
  }

  /// Looks for a newer apk and, off mobile data or when the user asked for it,
  /// downloads it.
  Future<CccCheckResult> check({bool download = false}) async {
    if (_busy) {
      return release.value == null
          ? CccCheckResult.upToDate
          : CccCheckResult.newer;
    }
    _busy = true;
    try {
      final build = await _host.build();
      mine.value = build;
      if (build.number <= 0) return CccCheckResult.notReleased;
      final device = await _host.device();
      final uri = cccReleaseUri(await _host.apiServer(), device.abi);
      if (uri == null) return CccCheckResult.failed;

      CccRelease? found;
      try {
        final answer =
            await _client.get(uri).timeout(const Duration(seconds: 20));
        // No file on the server: nothing was published for this kind of phone.
        if (answer.statusCode != 404) {
          if (answer.statusCode != 200) {
            throw HttpException('${answer.statusCode}', uri: uri);
          }
          found = cccParseRelease(utf8.decode(answer.bodyBytes), uri);
        }
      } catch (e) {
        debugPrint('ccc update: check failed: $e');
        // Keep what is shown: a download that is ready stays ready.
        return CccCheckResult.failed;
      }
      _checked = DateTime.now();

      if (found == null || found.build <= build.number) {
        release.value = null;
        _file = null;
        phase.value = CccUpdatePhase.idle;
        await _tidy(null);
        return CccCheckResult.upToDate;
      }

      release.value = found;
      final file = await _fileOf(found);
      await _tidy(file);
      if (await _isGood(file, found)) {
        _file = file;
        phase.value = CccUpdatePhase.ready;
        return CccCheckResult.newer;
      }
      if (device.metered && !download) {
        phase.value = CccUpdatePhase.available;
        return CccCheckResult.newer;
      }
      await _download(found, file);
      return CccCheckResult.newer;
    } catch (e) {
      debugPrint('ccc update: $e');
      return CccCheckResult.failed;
    } finally {
      _busy = false;
    }
  }

  /// The user tapped "Download" or "Retry".
  Future<void> download() => check(download: true);

  /// Opens the system installer on the downloaded apk.
  Future<void> install() async {
    final file = _file;
    final found = release.value;
    if (file == null || found == null) return;
    final why = await _host.install(file.path);
    if (why.isEmpty) return;
    debugPrint('ccc update: no installer: $why');
    await _host.openInBrowser(found.url);
  }

  Future<File> _fileOf(CccRelease r) async =>
      File('${(await _host.folder()).path}/CCC-${r.build}.apk');

  Future<bool> _isGood(File file, CccRelease r) async {
    if (!await file.exists()) return false;
    if (r.size > 0 && await file.length() != r.size) return false;
    return (await _host.sha256(file.path)).toLowerCase() == r.sha256;
  }

  Future<void> _download(CccRelease r, File file) async {
    phase.value = CccUpdatePhase.downloading;
    progress.value = 0;
    final part = File('${file.path}.part');
    try {
      await file.parent.create(recursive: true);
      final answer = await _client
          .send(http.Request('GET', r.url))
          .timeout(const Duration(seconds: 30));
      if (answer.statusCode != 200) {
        throw HttpException('${answer.statusCode}', uri: r.url);
      }
      final total = r.size > 0 ? r.size : (answer.contentLength ?? 0);
      final sink = part.openWrite();
      var got = 0;
      var shown = 0.0;
      try {
        await for (final chunk
            in answer.stream.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) {
            final now = (got / total).clamp(0.0, 1.0);
            if (now - shown >= 0.01 || now == 1.0) {
              shown = now;
              progress.value = now;
            }
          }
        }
      } finally {
        await sink.close();
      }
      if (!await _isGood(part, r)) {
        throw const FormatException('the download does not match its checksum');
      }
      await part.rename(file.path);
      _file = file;
      phase.value = CccUpdatePhase.ready;
    } catch (e) {
      debugPrint('ccc update: download failed: $e');
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      phase.value = CccUpdatePhase.failed;
    }
  }

  /// Removes old downloads; [keep] is the one that still counts.
  Future<void> _tidy(File? keep) async {
    try {
      final dir = await _host.folder();
      if (!await dir.exists()) return;
      final keepName = keep?.uri.pathSegments.last;
      await for (final f in dir.list()) {
        if (f is File && f.uri.pathSegments.last != keepName) {
          await f.delete();
        }
      }
    } catch (e) {
      debugPrint('ccc update: tidy: $e');
    }
  }
}
