// CCC home page: the account and its devices on the left, the chosen device
// (or the connect-by-ID page) on the right.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/ccc_devices_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

const double kCccSidebarWidth = 220;

/// What to open on a device.
enum CccConnectKind { desktop, fileTransfer, viewCamera, terminal, tcpTunneling }

typedef CccConnect = void Function(
    BuildContext context, CccDevice device, CccConnectKind kind);

void cccConnectDevice(BuildContext context, CccDevice device, CccConnectKind kind) {
  connect(context, device.id,
      isFileTransfer: kind == CccConnectKind.fileTransfer,
      isViewCamera: kind == CccConnectKind.viewCamera,
      isTerminal: kind == CccConnectKind.terminal,
      isTcpTunneling: kind == CccConnectKind.tcpTunneling);
}

IconData cccPlatformIcon(String platform) {
  switch (platform) {
    case kPeerPlatformAndroid:
      return Icons.phone_android;
    case kPeerPlatformMacOS:
      return Icons.laptop_mac;
    case kPeerPlatformLinux:
      return Icons.computer;
    default:
      return Icons.window;
  }
}

const kCccOnlineColor = Color(0xFF32BEA6);

class CccHome extends StatefulWidget {
  /// The prompts of the stock home page (install, upgrade, permissions).
  final Widget helpCards;

  /// Builds the connect-by-ID page around [header], the card showing this
  /// device's ID and password.
  final Widget Function(Widget header) assistBuilder;

  final VoidCallback onOpenSettings;
  final CccDevicesModel? model;
  final CccConnect? onConnect;

  const CccHome(
      {Key? key,
      required this.helpCards,
      required this.assistBuilder,
      required this.onOpenSettings,
      this.model,
      this.onConnect})
      : super(key: key);

  @override
  State<CccHome> createState() => _CccHomeState();
}

class _CccHomeState extends State<CccHome> {
  /// The chosen device ID; null shows the connect-by-ID page.
  String? _selected;

  /// Until the user picks something, a device is chosen for them: one that is
  /// online if there is one, else the first other device.
  bool _userPicked = false;
  Worker? _devicesWatch;
  Worker? _onlineWatch;
  late final Widget _assistPage;

  CccDevicesModel get _model => widget.model ?? cccDevices;

  @override
  void initState() {
    super.initState();
    _assistPage = widget.assistBuilder(const CccLocalIdCard());
    _model.start();
    _devicesWatch = ever(_model.devices, (_) => _onDevicesChanged());
    _onlineWatch = ever(_model.onlineIds, (_) => _onDevicesChanged());
    _onDevicesChanged();
  }

  @override
  void dispose() {
    _devicesWatch?.dispose();
    _onlineWatch?.dispose();
    super.dispose();
  }

  void _onDevicesChanged() {
    if (!mounted) return;
    String? next = _selected;
    if (next != null && _model.byId(next) == null) {
      next = null;
      _userPicked = false;
    }
    if (!_userPicked && (next == null || !_model.isOnline(next))) {
      final others =
          _model.devices.where((d) => d.id != _model.localId.value).toList();
      next = (others.firstWhereOrNull((d) => _model.isOnline(d.id)) ??
              others.firstWhereOrNull((d) => d.id == next) ??
              others.firstOrNull)
          ?.id;
    }
    if (next != _selected) {
      setState(() => _selected = next);
    }
  }

  void _select(String? id) {
    setState(() {
      _selected = id;
      _userPicked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: kCccSidebarWidth,
          child: Material(
            color: theme.colorScheme.background,
            child: _buildSidebar(context),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Container(
            color: theme.scaffoldBackgroundColor,
            child: IndexedStack(
              index: _selected == null ? 0 : 1,
              children: [
                _assistPage,
                Obx(() {
                  // Read all three first: Obx insists on observing something.
                  final devices = _model.devices.toList();
                  final onlineIds = _model.onlineIds.toSet();
                  final localId = _model.localId.value;
                  final device =
                      devices.firstWhereOrNull((d) => d.id == _selected);
                  if (device == null) return const SizedBox.shrink();
                  return CccDevicePage(
                    key: ValueKey(device.id),
                    device: device,
                    online: onlineIds.contains(device.id),
                    isLocal: device.id == localId,
                    onConnect: widget.onConnect ?? cccConnectDevice,
                  );
                }),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSidebar(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _AccountTile(),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SectionHeader(
                  icon: Icons.devices_outlined,
                  label: translate('My devices'),
                ),
                Obx(() => _buildDevices(context)),
                _SectionHeader(
                  icon: Icons.support_agent_outlined,
                  label: translate('Remote assistance'),
                ),
                _NavItem(
                  leading: const Icon(Icons.link, size: 18),
                  label: translate('Connect by ID'),
                  selected: _selected == null,
                  onTap: () => _select(null),
                ),
                widget.helpCards,
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        _NavItem(
          leading: const Icon(Icons.settings_outlined, size: 18),
          label: translate('Settings'),
          selected: false,
          onTap: widget.onOpenSettings,
        ).marginSymmetric(vertical: 6),
      ],
    );
  }

  Widget _buildDevices(BuildContext context) {
    final loggedIn = gFFI.userModel.userName.value.isNotEmpty;
    final devices = _model.devices.toList();
    final localId = _model.localId.value;
    final onlineIds = _model.onlineIds.toSet();
    hint(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 14, 8),
          child: Text(translate(text),
              style: Theme.of(context).textTheme.bodySmall),
        );
    if (!loggedIn) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          hint('Log in to see all your devices'),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: OutlinedButton(
              onPressed: loginDialog,
              child: Text(translate('Login')),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final d in devices)
          _NavItem(
            key: ValueKey('ccc-device-${d.id}'),
            leading: CccPlatformBadge(
                platform: d.platform, online: onlineIds.contains(d.id)),
            label: d.name,
            tag: d.id == localId ? translate('This device') : null,
            dot: onlineIds.contains(d.id),
            selected: _selected == d.id,
            onTap: () => _select(d.id),
          ),
        if (_model.loaded.value && devices.every((d) => d.id == localId))
          hint(
              'Install the app on your other devices and log in with the same account'),
      ],
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Obx(() {
      final user = gFFI.userModel;
      final name = user.displayName.value.isNotEmpty
          ? user.displayName.value
          : user.userName.value;
      final loggedIn = user.userName.value.isNotEmpty;
      return InkWell(
        onTap: loggedIn ? logOutConfirmDialog : loginDialog,
        child: Tooltip(
          message: translate(loggedIn ? 'Logout' : 'Login'),
          waitDuration: const Duration(milliseconds: 600),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 15,
                  backgroundColor: loggedIn
                      ? MyTheme.accent
                      : theme.dividerColor.withOpacity(0.25),
                  child: loggedIn
                      ? Text(name.characters.first.toUpperCase(),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600))
                      : Icon(Icons.person_outline,
                          size: 18, color: theme.textTheme.bodySmall?.color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    loggedIn ? name : translate('Not logged in'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                Icon(loggedIn ? Icons.logout : Icons.login,
                    size: 16, color: theme.textTheme.bodySmall?.color),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final String label;
  const _SectionHeader({Key? key, required this.icon, required this.label})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).textTheme.bodySmall?.color;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: color)),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final Widget leading;
  final String label;
  final String? tag;

  /// True shows the green "online" dot; null leaves no room for one.
  final bool? dot;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem(
      {Key? key,
      required this.leading,
      required this.label,
      required this.selected,
      required this.onTap,
      this.tag,
      this.dot})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.color;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: selected ? MyTheme.accent.withOpacity(0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 38,
            child: Row(
              children: [
                Container(
                  width: 3,
                  height: 16,
                  decoration: BoxDecoration(
                    color: selected ? MyTheme.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                SizedBox(
                  width: 14,
                  child: dot == true
                      ? Center(
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                                color: kCccOnlineColor, shape: BoxShape.circle),
                          ),
                        )
                      : null,
                ),
                IconTheme.merge(
                    data: IconThemeData(color: selected ? MyTheme.accent : null),
                    child: leading),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.normal),
                  ),
                ),
                if (tag != null)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      border: Border.all(
                          color: small?.withOpacity(0.4) ?? Colors.grey),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child:
                        Text(tag!, style: TextStyle(fontSize: 11, color: small)),
                  ),
                const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CccPlatformBadge extends StatelessWidget {
  final String platform;
  final bool online;
  final double size;
  const CccPlatformBadge(
      {Key? key, required this.platform, required this.online, this.size = 22})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: online ? MyTheme.accent : Colors.grey.withOpacity(0.55),
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      child: Icon(cccPlatformIcon(platform),
          size: size * 0.64, color: Colors.white),
    );
  }
}

/// The right side for one of the account's devices.
class CccDevicePage extends StatelessWidget {
  final CccDevice device;
  final bool online;
  final bool isLocal;
  final CccConnect onConnect;

  const CccDevicePage(
      {Key? key,
      required this.device,
      required this.online,
      required this.isLocal,
      required this.onConnect})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      'ID ${formatID(device.id)}',
      if (device.owner.isNotEmpty) device.owner,
      if (device.system.isNotEmpty) device.system,
    ].join('  ·  ');
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _StatusPill(online: online),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Flexible(
                    child: Text(details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: device.id));
                      showToast(translate('Copied'));
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(Icons.copy,
                          size: 14, color: theme.textTheme.bodySmall?.color),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _Hero(
                device: device,
                online: online,
                onTap: isLocal
                    ? null
                    : () => onConnect(context, device, CccConnectKind.desktop),
              ),
              if (!isLocal) _buildActions(context),
              const SizedBox(height: 14),
              Text(
                translate(isLocal
                    ? 'Install the app on your other devices and log in with the same account'
                    : (online
                        ? 'Devices of your account connect without a password'
                        : (device.platform == kPeerPlatformAndroid
                            ? 'To control this phone, open the app on it and turn on screen sharing'
                            : 'The device is offline'))),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    final isPhone = device.platform == kPeerPlatformAndroid;
    final actions = <(IconData, String, CccConnectKind)>[
      (Icons.folder_copy_outlined, 'Transfer file', CccConnectKind.fileTransfer),
      if (!isViewCameraMenuHidden())
        (Icons.videocam_outlined, 'View camera', CccConnectKind.viewCamera),
      if (!isPhone && !isTerminalMenuHidden())
        (Icons.terminal, 'Terminal', CccConnectKind.terminal),
      if (!isPhone && !isTcpTunnelingMenuHidden())
        (Icons.lan_outlined, 'TCP tunneling', CccConnectKind.tcpTunneling),
    ];
    final border = BorderSide(color: Theme.of(context).dividerColor);
    return Container(
      height: 52,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.background,
        border: Border(left: border, right: border, bottom: border),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const VerticalDivider(width: 1, indent: 16, endIndent: 16),
              Expanded(
                child: InkWell(
                  onTap: () => onConnect(context, device, actions[i].$3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(actions[i].$1, size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(translate(actions[i].$2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final bool online;
  const _StatusPill({Key? key, required this.online}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final color = online ? kCccOnlineColor : Colors.grey;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(translate(online ? 'Online' : 'Offline'),
              style: TextStyle(fontSize: 12, color: color)),
        ],
      ),
    );
  }
}

/// The large "enter desktop" card of a device.
class _Hero extends StatefulWidget {
  final CccDevice device;
  final bool online;

  /// Null for the device we run on: there is nothing to enter.
  final VoidCallback? onTap;
  const _Hero(
      {Key? key, required this.device, required this.online, this.onTap})
      : super(key: key);

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final colors = widget.online
        ? const [Color(0xFF0A5BD8), Color(0xFF2C8CFF), Color(0xFF7CC0FF)]
        : const [Color(0xFF5B6675), Color(0xFF8793A3), Color(0xFFB3BCC8)];
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 220,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.vertical(
                top: const Radius.circular(8),
                bottom: Radius.circular(enabled ? 0 : 8)),
            gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors),
          ),
          child: Stack(
            children: [
              Positioned(
                right: -36,
                bottom: -52,
                child: Icon(cccPlatformIcon(widget.device.platform),
                    size: 230, color: Colors.white.withOpacity(0.13)),
              ),
              if (enabled)
                Positioned.fill(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    color: Colors.black.withOpacity(_hover ? 0.12 : 0),
                  ),
                ),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      translate(enabled ? 'Enter desktop' : 'This device'),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w500),
                    ),
                    if (enabled) ...[
                      const SizedBox(width: 10),
                      const Icon(Icons.arrow_forward,
                          color: Colors.white, size: 22),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// This device's ID and one-time password, shown next to the remote ID box.
class CccLocalIdCard extends StatelessWidget {
  const CccLocalIdCard({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
          builder: (context, model, _) => _build(context, model)),
    );
  }

  Widget _build(BuildContext context, ServerModel model) {
    final theme = Theme.of(context);
    final label = TextStyle(
        fontSize: 13, color: theme.textTheme.titleLarge?.color?.withOpacity(0.5));
    final showOneTime = model.approveMode != 'click' &&
        model.verificationMethod != kUsePermanentPassword;
    copy(String text) {
      Clipboard.setData(ClipboardData(text: text));
      showToast(translate('Copied'));
    }

    iconButton(IconData icon, String tip, VoidCallback onTap) => Tooltip(
          message: translate(tip),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(icon, size: 16, color: theme.textTheme.bodySmall?.color),
            ),
          ),
        );

    return Container(
      width: 196,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.fromLTRB(18, 24, 12, 18),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(13)),
        border: Border.all(color: theme.colorScheme.background),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(translate('Your Desktop'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.merge(const TextStyle(height: 1))),
          const SizedBox(height: 16),
          Text(translate('ID'), style: label),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: model.serverId,
            builder: (context, value, _) => Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      onDoubleTap: () => copy(value.text),
                      child: Text(value.text.isEmpty ? '-' : value.text,
                          style: const TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w500)),
                    ),
                  ),
                ),
                iconButton(Icons.copy, 'Copy', () => copy(value.text)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(translate('One-time Password'),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: label),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: model.serverPasswd,
            builder: (context, value, _) => Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      onDoubleTap: showOneTime ? () => copy(value.text) : null,
                      child: Text(value.text.isEmpty ? '-' : value.text,
                          style: const TextStyle(fontSize: 16)),
                    ),
                  ),
                ),
                if (showOneTime)
                  iconButton(Icons.refresh, 'Refresh Password',
                      () => bind.mainUpdateTemporaryPassword()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
