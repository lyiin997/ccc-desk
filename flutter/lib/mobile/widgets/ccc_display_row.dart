// CCC: the monitor buttons in the options sheet of a phone: one for each
// monitor of the remote computer, and one that shows them all side by side
// (see models/ccc_mobile_strip.dart).

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/ccc_mobile_strip.dart';

class CccDisplayRow extends StatelessWidget {
  /// How many monitors the remote computer has.
  final int count;

  /// The monitor shown now, or [kAllDisplayValue].
  final int current;
  final void Function(int display) onPick;

  const CccDisplayRow({
    Key? key,
    required this.count,
    required this.current,
    required this.onPick,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final selectedBg = theme.colorScheme.primary.withOpacity(0.6);
    final plain = dark ? Colors.grey : Colors.black87;

    Widget button(int display, Widget Function(Color color) child,
        {double? width}) {
      final selected = display == current;
      return InkWell(
        key: ValueKey('ccc-display-$display'),
        onTap: () => onPick(display),
        child: Ink(
          width: width,
          height: 40,
          padding: width == null
              ? const EdgeInsets.symmetric(horizontal: 12)
              : EdgeInsets.zero,
          decoration: BoxDecoration(
            border: Border.all(color: theme.hintColor),
            borderRadius: BorderRadius.circular(2),
            color: selected ? selectedBg : null,
          ),
          child: Center(
              widthFactor: 1, child: child(selected ? Colors.white : plain)),
        ),
      );
    }

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        button(
          kAllDisplayValue,
          (color) => Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.view_column_outlined, size: 20, color: color),
            const SizedBox(width: 6),
            Text(translate('All monitors'),
                style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          ]),
        ),
        for (var i = 0; i < count; i++)
          button(
            i,
            (color) => Text('${i + 1}',
                style: TextStyle(color: color, fontWeight: FontWeight.bold)),
            width: 40,
          ),
      ],
    );
  }
}

/// Hook for the mobile `showOptions`: the row for the session [id], or null
/// when the remote side cannot show all its monitors at once and the upstream
/// buttons are used.
Widget? cccMobileDisplayRow(String id) {
  final pi = gFFI.ffiModel.pi;
  if (!cccMobileStripSupported(pi)) return null;
  final privacyMode = PrivacyModeState.find(id);
  if (privacyMode.value.isNotEmpty &&
      !allowDisplaySwitchInPrivacyMode(pi, privacyMode.value)) {
    return null;
  }
  return Padding(
    padding: const EdgeInsets.only(top: 8),
    child: CccDisplayRow(
      count: pi.displays.length,
      current: pi.currentDisplay,
      onPick: (display) {
        if (display == pi.currentDisplay) return;
        openMonitorInTheSameTab(display, gFFI, pi);
        gFFI.dialogManager.dismissAll();
      },
    ),
  );
}
