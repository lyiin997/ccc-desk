// CCC: the devices signed in to the current account, with their online state.
// Shown as "My devices" on the home page.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/ccc_account.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

/// Maps the "os" text a device reports (for example "windows / Windows 10 Pro")
/// to one of the `kPeerPlatform*` names. Empty when it says nothing we know.
String cccPlatformOf(String os) {
  final s = os.toLowerCase();
  if (s.contains('android')) return kPeerPlatformAndroid;
  if (s.contains('windows')) return kPeerPlatformWindows;
  if (s.contains('mac') || s.contains('darwin')) return kPeerPlatformMacOS;
  if (s.contains('linux')) return kPeerPlatformLinux;
  return '';
}

class CccDevice {
  final String id;
  final String hostname;
  final String username;
  final String os;
  final String alias;

  const CccDevice(
      {required this.id,
      this.hostname = '',
      this.username = '',
      this.os = '',
      this.alias = ''});

  /// Null when [json] is not a device entry.
  static CccDevice? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = (json['id'] ?? '').toString().trim();
    if (id.isEmpty) return null;
    text(String key) => (json[key] ?? '').toString().trim();
    return CccDevice(
        id: id,
        hostname: text('hostname'),
        username: text('username'),
        os: text('os'),
        alias: text('alias'));
  }

  /// What to call the device: its alias, else its host name, else its ID.
  String get name =>
      alias.isNotEmpty ? alias : (hostname.isNotEmpty ? hostname : id);

  String get platform => cccPlatformOf(os);

  /// "user@host", or whichever of the two is known.
  String get owner => username.isNotEmpty && hostname.isNotEmpty
      ? '$username@$hostname'
      : (username.isNotEmpty ? username : hostname);

  /// The readable part of [os]: "windows / Windows 10 Pro" gives "Windows 10 Pro".
  String get system {
    final i = os.indexOf('/');
    return (i < 0 ? os : os.substring(i + 1)).trim();
  }
}

/// Puts the device with [localId] first and drops repeated IDs.
List<CccDevice> cccOrderDevices(Iterable<CccDevice> devices, String localId) {
  final seen = <String>{};
  final local = <CccDevice>[];
  final others = <CccDevice>[];
  for (final d in devices) {
    if (!seen.add(d.id)) continue;
    (d.id == localId ? local : others).add(d);
  }
  return [...local, ...others];
}

class CccDevicesModel {
  static const _cbQueryOnlines = 'callback_query_onlines';
  static const _handlerName = 'ccc_devices';
  static const _listInterval = Duration(seconds: 60);
  static const _onlineInterval = Duration(seconds: 10);

  final RxList<CccDevice> devices = <CccDevice>[].obs;
  final RxSet<String> onlineIds = <String>{}.obs;

  /// The ID of the device we run on.
  final RxString localId = ''.obs;

  /// True once the account server has answered for the current account.
  final RxBool loaded = false.obs;

  bool _started = false;
  Timer? _listTimer;
  Timer? _onlineTimer;
  Worker? _userWatch;
  Future<void>? _refreshing;
  int _waitForLocal = 0;

  bool isOnline(String id) => onlineIds.contains(id);

  CccDevice? byId(String id) => devices.firstWhereOrNull((d) => d.id == id);

  /// Starts following the signed-in account. Safe to call again.
  void start() {
    if (_started) return;
    _started = true;
    platformFFI.registerEventHandler(_cbQueryOnlines, _handlerName,
        (evt) async {
      applyOnlineEvent(evt);
    });
    _userWatch = ever(gFFI.userModel.userName, (_) {
      // Signing in binds this device a moment later; look again until it shows.
      _waitForLocal = 3;
      refresh();
    });
    _listTimer = Timer.periodic(_listInterval, (_) => refresh());
    _onlineTimer = Timer.periodic(_onlineInterval, (_) => queryOnlines());
    refresh();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    platformFFI.unregisterEventHandler(_cbQueryOnlines, _handlerName);
    _userWatch?.dispose();
    _listTimer?.cancel();
    _onlineTimer?.cancel();
  }

  /// Loads the list again from the account server.
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) return running;
    final f = _refresh().whenComplete(() => _refreshing = null);
    _refreshing = f;
    return f;
  }

  Future<void> _refresh() async {
    if (!gFFI.userModel.isLogin) {
      devices.clear();
      onlineIds.clear();
      loaded.value = false;
      return;
    }
    try {
      if (localId.isEmpty) {
        localId.value = await bind.mainGetMyId();
      }
      final list = (await CccAccount.devices())
          .map(CccDevice.fromJson)
          .whereType<CccDevice>();
      if (!gFFI.userModel.isLogin) return;
      devices.assignAll(cccOrderDevices(list, localId.value));
      onlineIds.removeWhere((id) => byId(id) == null);
      loaded.value = true;
      queryOnlines();
      if (_waitForLocal > 0 && byId(localId.value) == null) {
        _waitForLocal -= 1;
        Timer(const Duration(seconds: 3), refresh);
      } else {
        _waitForLocal = 0;
      }
    } catch (e) {
      // Keep what we have; the next round tries again.
      debugPrint('ccc: loading the account devices failed: $e');
    }
  }

  /// Asks the ID server which of the devices are online; the answer arrives as
  /// a `callback_query_onlines` event.
  void queryOnlines() {
    if (devices.isEmpty) return;
    try {
      bind.queryOnlines(ids: devices.map((d) => d.id).toList(growable: false));
    } catch (e) {
      debugPrint('ccc: query onlines failed: $e');
    }
  }

  /// Applies a `callback_query_onlines` event: two comma separated ID lists.
  void applyOnlineEvent(Map<String, dynamic> evt) {
    ids(String key) => (evt[key] ?? '')
        .toString()
        .split(',')
        .where((id) => id.isNotEmpty && byId(id) != null);
    final next = onlineIds.toSet()
      ..addAll(ids('onlines'))
      ..removeAll(ids('offlines'));
    if (!setEquals(next, onlineIds.toSet())) {
      onlineIds.assignAll(next);
    }
  }
}

/// The model the home page uses.
final cccDevices = CccDevicesModel();
