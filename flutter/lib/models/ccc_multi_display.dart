// CCC: how a remote computer with several monitors opens.
//
// "All": every monitor side by side in one window, as one long strip, so there
// is nothing to switch. "Single": one monitor at a time, switched from the
// toolbar. The default comes from a local setting; what the user then picks in
// the toolbar is remembered for that device.
//
// A phone shows the strip too; it is drawn by ccc_mobile_strip.dart.

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/ccc_mobile_strip.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Local option with the default mode. Empty means [kCccMultiDisplayAll].
const kCccOptionMultiDisplayDefault = 'ccc-multi-display-default';
const kCccMultiDisplayAll = 'all';
const kCccMultiDisplaySingle = 'single';

/// Per-device option: the mode the user last picked in the toolbar.
const kCccPeerOptionDisplayMode = 'ccc-display-mode';

/// Per-device option: set once the strip has been scaled to fit the window.
const kCccPeerOptionStripFitted = 'ccc-strip-fitted';

String cccDisplayModeOf(int display) =>
    display == kAllDisplayValue ? kCccMultiDisplayAll : kCccMultiDisplaySingle;

/// The default mode as stored in the settings.
String cccMultiDisplayDefault() =>
    bind.mainGetLocalOption(key: kCccOptionMultiDisplayDefault) ==
            kCccMultiDisplaySingle
        ? kCccMultiDisplaySingle
        : kCccMultiDisplayAll;

Future<void> cccSetMultiDisplayDefault(String mode) => bind.mainSetLocalOption(
    key: kCccOptionMultiDisplayDefault,
    value: mode == kCccMultiDisplaySingle ? kCccMultiDisplaySingle : '');

/// Which display a new session should open, or null to keep the one the remote
/// side chose. Only [kAllDisplayValue] is ever forced.
int? cccPickInitialDisplay({
  required bool desktop,
  required bool defaultConn,
  required bool supportsMultiDisplay,
  required int sessionsCount,
  required bool individualWindows,
  required int displayCount,
  required String globalDefault,
  required String remembered,
}) {
  if (!desktop || !defaultConn || !supportsMultiDisplay) return null;
  // Extra windows of the same device each show the monitor they were opened for.
  if (sessionsCount > 1 || individualWindows) return null;
  if (displayCount <= 1) return null;
  final mode =
      remembered == kCccMultiDisplayAll || remembered == kCccMultiDisplaySingle
          ? remembered
          : (globalDefault == kCccMultiDisplaySingle
              ? kCccMultiDisplaySingle
              : kCccMultiDisplayAll);
  return mode == kCccMultiDisplayAll ? kAllDisplayValue : null;
}

/// Hook for `FfiModel.handlePeerInfo`: the display to switch to once the first
/// image arrives, when the user has not picked one in this session.
int? cccInitialDisplay(FfiModel model, String peerId) {
  final ffi = model.parent.target;
  if (ffi == null) return null;
  try {
    final pi = model.pi;
    final picked = cccPickInitialDisplay(
      desktop: isDesktop || isMobile,
      defaultConn: ffi.connType == ConnType.defaultConn,
      supportsMultiDisplay:
          isMobile ? cccMobileStripSupported(pi) : pi.isSupportMultiDisplay,
      sessionsCount:
          bind.peerGetSessionsCount(id: peerId, connType: ffi.connType.index),
      individualWindows: bind.sessionGetDisplaysAsIndividualWindows(
              sessionId: ffi.sessionId) ==
          'Y',
      displayCount: pi.displays.length,
      globalDefault: cccMultiDisplayDefault(),
      remembered: bind.mainGetPeerOptionSync(
          id: peerId, key: kCccPeerOptionDisplayMode),
    );
    if (picked == kAllDisplayValue) _fitStripOnce(ffi, peerId);
    return picked;
  } catch (e) {
    debugPrint('ccc multi display: $e');
    return null;
  }
}

/// A strip of several monitors is far wider than the window. The first time it
/// is shown for a device, scale it to fit; afterwards the view style is the
/// user's to change.
void _fitStripOnce(FFI ffi, String peerId) {
  if (bind.mainGetPeerOptionSync(id: peerId, key: kCccPeerOptionStripFitted) ==
      'Y') {
    return;
  }
  bind.sessionPeerOption(
      sessionId: ffi.sessionId, name: kCccPeerOptionStripFitted, value: 'Y');
  bind
      .sessionSetViewStyle(
          sessionId: ffi.sessionId, value: kRemoteViewStyleAdaptive)
      .then((_) => ffi.canvasModel.updateViewStyle())
      .catchError((e) => debugPrint('ccc multi display: $e'));
}

/// Hook for `openMonitorInTheSameTab`: remember what the user picked.
void cccRememberDisplayChoice(FFI ffi, int display) {
  if (!(isDesktop || isMobile) || ffi.connType != ConnType.defaultConn) {
    return;
  }
  try {
    bind.sessionPeerOption(
        sessionId: ffi.sessionId,
        name: kCccPeerOptionDisplayMode,
        value: cccDisplayModeOf(display));
  } catch (e) {
    debugPrint('ccc multi display: $e');
  }
}
