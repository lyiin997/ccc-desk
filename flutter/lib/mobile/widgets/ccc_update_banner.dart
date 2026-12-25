// CCC: what the user sees of the in-app update (models/ccc_update.dart): a strip
// on top of the home page, a question once the download is ready, and a row in
// the settings.

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/ccc_update.dart';
import 'package:get/get.dart';
import 'package:settings_ui/settings_ui.dart';

/// Hook for the home page: the page with the update strip on top of it.
Widget cccWithUpdateBanner(Widget page) => isAndroid
    ? Column(children: [const CccUpdateBanner(), Expanded(child: page)])
    : page;

class CccUpdateBanner extends StatefulWidget {
  const CccUpdateBanner({super.key, this.updater});

  /// For tests; the app uses the one updater.
  final CccUpdater? updater;

  @override
  State<CccUpdateBanner> createState() => _CccUpdateBannerState();
}

class _CccUpdateBannerState extends State<CccUpdateBanner>
    with WidgetsBindingObserver {
  late final CccUpdater _updater = widget.updater ?? CccUpdater.instance;
  Worker? _worker;

  /// The build the user was already asked about, so as to ask once.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _worker = ever<CccUpdatePhase>(_updater.phase, (_) => _askWhenReady());
    if (widget.updater == null) _updater.start();
    WidgetsBinding.instance.addPostFrameCallback((_) => _askWhenReady());
  }

  @override
  void dispose() {
    _worker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _updater.onResumed();
      _askWhenReady();
    }
  }

  /// Asks to install, but never on top of a remote session or another dialog.
  void _askWhenReady() {
    if (!mounted || _updater.phase.value != CccUpdatePhase.ready) return;
    final r = _updater.release.value;
    if (r == null || _asked == r.build) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _asked = r.build;
    showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(translate('New version available')),
        content: Text(
            '${translate('The new version is ready to install')}\n${r.label}'),
        actions: [
          TextButton(
            key: const ValueKey('ccc-update-later'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(translate('Later')),
          ),
          TextButton(
            key: const ValueKey('ccc-update-install-now'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(translate('Install')),
          ),
        ],
      ),
    ).then((yes) {
      if (yes == true) _updater.install();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final phase = _updater.phase.value;
      final r = _updater.release.value;
      if (r == null || phase == CccUpdatePhase.idle) {
        return const SizedBox.shrink();
      }
      late final String text;
      String? button;
      VoidCallback? onTap;
      switch (phase) {
        case CccUpdatePhase.available:
          text = [translate('New version available'), r.sizeLabel]
              .where((s) => s.isNotEmpty)
              .join(' · ');
          button = translate('Download');
          onTap = _updater.download;
          break;
        case CccUpdatePhase.downloading:
          text =
              '${translate('Downloading the new version')} ${(_updater.progress.value * 100).toStringAsFixed(0)}%';
          break;
        case CccUpdatePhase.ready:
          text = translate('The new version is ready to install');
          button = translate('Install');
          onTap = _updater.install;
          break;
        case CccUpdatePhase.failed:
          text = translate('The update could not be downloaded');
          button = translate('Retry');
          onTap = _updater.download;
          break;
        case CccUpdatePhase.idle:
          text = '';
          break;
      }
      final scheme = Theme.of(context).colorScheme;
      return Material(
        key: const ValueKey('ccc-update-banner'),
        color: MyTheme.accent.withOpacity(0.12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Row(
                children: [
                  Icon(Icons.system_update, size: 20, color: MyTheme.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(text,
                        style: TextStyle(fontSize: 14, color: scheme.onSurface)),
                  ),
                  if (button != null)
                    TextButton(
                      key: const ValueKey('ccc-update-action'),
                      onPressed: onTap,
                      child: Text(button),
                    )
                  else
                    const SizedBox(height: 40),
                ],
              ),
            ),
            if (phase == CccUpdatePhase.downloading)
              LinearProgressIndicator(
                value: _updater.progress.value <= 0
                    ? null
                    : _updater.progress.value,
                minHeight: 2,
              ),
          ],
        ),
      );
    });
  }
}

/// Hook for the settings: "Check for updates", with the build of this apk.
SettingsTile cccUpdateSettingsTile({CccUpdater? updater}) {
  final u = updater ?? CccUpdater.instance;
  return SettingsTile(
    key: const ValueKey('ccc-check-update'),
    leading: const Icon(Icons.system_update),
    title: Text(translate('Check for updates')),
    value: Obx(() => Text(u.mine.value.label)),
    onPressed: (context) async {
      switch (await u.check()) {
        case CccCheckResult.upToDate:
        case CccCheckResult.notReleased:
          showToast(translate('This is the latest version'));
          break;
        case CccCheckResult.failed:
          showToast(translate('Could not check for updates'));
          break;
        case CccCheckResult.newer:
          showToast(translate('New version available'));
          break;
      }
    },
  );
}
