import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/ccc_multi_display.dart';
import 'package:flutter_test/flutter_test.dart';

int? pick({
  bool desktop = true,
  bool defaultConn = true,
  bool supportsMultiDisplay = true,
  int sessionsCount = 1,
  bool individualWindows = false,
  int displayCount = 2,
  String globalDefault = kCccMultiDisplayAll,
  String remembered = '',
}) =>
    cccPickInitialDisplay(
      desktop: desktop,
      defaultConn: defaultConn,
      supportsMultiDisplay: supportsMultiDisplay,
      sessionsCount: sessionsCount,
      individualWindows: individualWindows,
      displayCount: displayCount,
      globalDefault: globalDefault,
      remembered: remembered,
    );

void main() {
  group('cccPickInitialDisplay', () {
    test('two monitors open as one strip by default', () {
      expect(pick(), kAllDisplayValue);
      expect(pick(displayCount: 3), kAllDisplayValue);
      // An unset or unknown setting falls back to the strip.
      expect(pick(globalDefault: ''), kAllDisplayValue);
      expect(pick(globalDefault: 'whatever'), kAllDisplayValue);
    });

    test('a single monitor is left alone', () {
      expect(pick(displayCount: 1), isNull);
      expect(pick(displayCount: 0), isNull);
    });

    test('the setting can turn the strip off', () {
      expect(pick(globalDefault: kCccMultiDisplaySingle), isNull);
    });

    test('what the user picked for the device wins over the setting', () {
      expect(
          pick(
              globalDefault: kCccMultiDisplaySingle,
              remembered: kCccMultiDisplayAll),
          kAllDisplayValue);
      expect(
          pick(
              globalDefault: kCccMultiDisplayAll,
              remembered: kCccMultiDisplaySingle),
          isNull);
      // Garbage in the device option is ignored.
      expect(pick(remembered: 'x'), kAllDisplayValue);
      expect(pick(globalDefault: kCccMultiDisplaySingle, remembered: 'x'),
          isNull);
    });

    test('never forced where the strip does not apply', () {
      expect(pick(desktop: false), isNull);
      expect(pick(defaultConn: false), isNull);
      expect(pick(supportsMultiDisplay: false), isNull);
      // A second window of the same device shows the monitor it was opened for.
      expect(pick(sessionsCount: 2), isNull);
      expect(pick(individualWindows: true), isNull);
      expect(pick(remembered: kCccMultiDisplayAll, individualWindows: true),
          isNull);
    });
  });

  test('cccDisplayModeOf', () {
    expect(cccDisplayModeOf(kAllDisplayValue), kCccMultiDisplayAll);
    expect(cccDisplayModeOf(0), kCccMultiDisplaySingle);
    expect(cccDisplayModeOf(1), kCccMultiDisplaySingle);
  });
}
