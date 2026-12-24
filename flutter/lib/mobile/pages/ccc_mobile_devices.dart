// CCC: the account and its devices at the top of the mobile connection page.
// Tapping a device enters its desktop; the "more" button offers the rest.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/ccc_home.dart';
import 'package:flutter_hbb/models/ccc_devices_model.dart';
import 'package:get/get.dart';

/// The switch that lets other devices control this phone: on Android that is
/// the screen sharing service.
class CccSharingControl {
  final Listenable listenable;
  final bool Function() isOn;
  final VoidCallback toggle;

  /// Showing the screen and taking touches are two permissions of the system.
  /// These two are about the second; null where there is no such difference.
  final bool Function()? inputOn;
  final VoidCallback? toggleInput;

  const CccSharingControl(
      {required this.listenable,
      required this.isOn,
      required this.toggle,
      this.inputOn,
      this.toggleInput});

  static CccSharingControl? forThisDevice() => isAndroid
      ? CccSharingControl(
          listenable: gFFI.serverModel,
          isOn: () => gFFI.serverModel.isStart,
          toggle: () => gFFI.serverModel.toggleService(),
          inputOn: () => gFFI.serverModel.inputOk,
          toggleInput: () => gFFI.serverModel.toggleInput())
      : null;
}

class CccMobileDevices extends StatefulWidget {
  final CccDevicesModel? model;
  final CccConnect? onConnect;

  /// Defaults to [CccSharingControl.forThisDevice].
  final CccSharingControl? sharing;

  const CccMobileDevices({Key? key, this.model, this.onConnect, this.sharing})
      : super(key: key);

  @override
  State<CccMobileDevices> createState() => _CccMobileDevicesState();
}

class _CccMobileDevicesState extends State<CccMobileDevices> {
  CccDevicesModel get _model => widget.model ?? cccDevices;
  CccConnect get _connect => widget.onConnect ?? cccConnectDevice;
  late final CccSharingControl? _sharing =
      widget.sharing ?? CccSharingControl.forThisDevice();

  @override
  void initState() {
    super.initState();
    _model.start();
  }

  @override
  void dispose() {
    // The page is rebuilt each time its tab is shown; no need to keep polling
    // while it is away.
    _model.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        constraints: kMobilePageConstraints,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Material(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(13),
          clipBehavior: Clip.antiAlias,
          child: Obx(() => _buildContent(context)),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final user = gFFI.userModel;
    final userName = user.userName.value;
    final displayName = user.displayName.value;
    final devices = _model.devices.toList();
    final localId = _model.localId.value;
    final onlineIds = _model.onlineIds.toSet();
    final loaded = _model.loaded.value;
    final loggedIn = userName.isNotEmpty;
    final small = Theme.of(context).textTheme.bodySmall;

    hint(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Text(translate(text), style: small),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _AccountRow(
            name: displayName.isNotEmpty ? displayName : userName,
            loggedIn: loggedIn),
        if (!loggedIn) hint('Log in to see all your devices'),
        if (loggedIn) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Icon(Icons.devices, size: 16, color: small?.color),
                const SizedBox(width: 8),
                Text(translate('My devices'),
                    style: TextStyle(fontSize: 13, color: small?.color)),
              ],
            ),
          ),
          for (final d in devices) ...[
            _DeviceRow(
              key: ValueKey('ccc-mobile-device-${d.id}'),
              device: d,
              online: onlineIds.contains(d.id),
              isLocal: d.id == localId,
              onConnect: _connect,
            ),
            if (d.id == localId && _sharing != null)
              _SharingRow(control: _sharing!),
          ],
          const SizedBox(height: 8),
          if (loaded && devices.every((d) => d.id == localId))
            hint(
                'Install the app on your other devices and log in with the same account')
          else if (devices.any((d) => d.id != localId))
            hint('Devices of your account connect without a password'),
        ],
      ],
    );
  }
}

class _AccountRow extends StatelessWidget {
  final String name;
  final bool loggedIn;
  const _AccountRow({Key? key, required this.name, required this.loggedIn})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.color;
    return InkWell(
      key: const ValueKey('ccc-mobile-account'),
      onTap: loggedIn ? logOutConfirmDialog : loginDialog,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: loggedIn
                  ? MyTheme.accent
                  : theme.dividerColor.withOpacity(0.25),
              child: loggedIn
                  ? Text(name.characters.first.toUpperCase(),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600))
                  : Icon(Icons.person_outline, size: 22, color: small),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                loggedIn ? name : translate('Not logged in'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
              ),
            ),
            if (loggedIn)
              Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.logout, size: 20, color: small),
              )
            else
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                decoration: BoxDecoration(
                  color: MyTheme.accent,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(translate('Login'),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500)),
              ),
          ],
        ),
      ),
    );
  }
}

class _SharingRow extends StatelessWidget {
  final CccSharingControl control;
  const _SharingRow({Key? key, required this.control}) : super(key: key);

  Widget _row(BuildContext context, String text, String key, bool value,
      VoidCallback toggle) {
    final small = Theme.of(context).textTheme.bodySmall?.color;
    return InkWell(
      onTap: toggle,
      child: Padding(
        // Lines up with the device name above.
        padding: const EdgeInsets.fromLTRB(66, 0, 8, 2),
        child: Row(
          children: [
            Expanded(
              child: Text(translate(text),
                  style: TextStyle(fontSize: 13, color: small)),
            ),
            Switch(
              key: ValueKey(key),
              value: value,
              onChanged: (_) => toggle(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inputOn = control.inputOn;
    final toggleInput = control.toggleInput;
    return AnimatedBuilder(
      animation: control.listenable,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(context, 'Allow remote control of this device',
              'ccc-mobile-sharing', control.isOn(), control.toggle),
          // Without it the other side sees this screen but cannot touch it.
          if (control.isOn() && inputOn != null && toggleInput != null)
            _row(context, 'Let the remote side tap and type (accessibility permission)', 'ccc-mobile-input', inputOn(),
                toggleInput),
        ],
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  final CccDevice device;
  final bool online;
  final bool isLocal;
  final CccConnect onConnect;

  const _DeviceRow(
      {Key? key,
      required this.device,
      required this.online,
      required this.isLocal,
      required this.onConnect})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall?.color;
    return InkWell(
      onTap: isLocal
          ? null
          : () => onConnect(context, device, CccConnectKind.desktop),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
        child: Row(
          children: [
            CccPlatformBadge(
                platform: device.platform, online: online, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          device.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w500),
                        ),
                      ),
                      if (isLocal)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            border: Border.all(
                                color: small?.withOpacity(0.4) ?? Colors.grey),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(translate('This device'),
                              style: TextStyle(fontSize: 11, color: small)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: online
                              ? kCccOnlineColor
                              : Colors.grey.withOpacity(0.6),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${translate(online ? 'Online' : 'Offline')}  ·  ${formatID(device.id)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: small),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (isLocal)
              const SizedBox(width: 12, height: 48)
            else
              IconButton(
                key: ValueKey('ccc-mobile-more-${device.id}'),
                icon: Icon(Icons.more_horiz, color: small),
                onPressed: () => _showActions(context),
              ),
          ],
        ),
      ),
    );
  }

  void _showActions(BuildContext context) {
    final isPhone = device.platform == kPeerPlatformAndroid;
    final actions = <(IconData, String, CccConnectKind)>[
      (Icons.desktop_windows_outlined, 'Enter desktop', CccConnectKind.desktop),
      (
        Icons.folder_copy_outlined,
        'Transfer file',
        CccConnectKind.fileTransfer
      ),
      if (!isViewCameraMenuHidden())
        (Icons.videocam_outlined, 'View camera', CccConnectKind.viewCamera),
      if (!isPhone && !isTerminalMenuHidden())
        (Icons.terminal, 'Terminal', CccConnectKind.terminal),
    ];
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: CccPlatformBadge(
                  platform: device.platform, online: online, size: 38),
              title: Text(device.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  [
                    'ID ${formatID(device.id)}',
                    if (device.system.isNotEmpty) device.system,
                  ].join('  ·  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                icon: const Icon(Icons.copy, size: 20),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: device.id));
                  showToast(translate('Copied'));
                },
              ),
            ),
            const Divider(height: 1),
            for (final a in actions)
              ListTile(
                leading: Icon(a.$1),
                title: Text(translate(a.$2)),
                onTap: () {
                  Navigator.of(sheet).pop();
                  onConnect(context, device, a.$3);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
