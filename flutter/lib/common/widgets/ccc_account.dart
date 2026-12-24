// CCC account additions: sign up / reset password with an e-mail verification code,
// and binding this device to the signed-in account so that the account's other
// devices can reach it without a password.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import '../../utils/http_service.dart' as http;

/// Config option holding the secret this device received when it signed in.
/// Must match `OPTION_DEVICE_SECRET` in `src/ccc_account.rs`.
const kCccOptionDeviceSecret = 'ccc-device-secret';

/// "N" on a device turns off password-less access from its account.
/// Must match `OPTION_ALLOW_ACCOUNT_ACCESS` in `src/ccc_account.rs`.
const kCccOptionAllowAccountAccess = 'ccc-allow-account-access';

const kCccSceneRegister = 'register';
const kCccSceneReset = 'reset';

const kCccPasswordMinLength = 8;
const kCccPasswordMaxLength = 32;
const kCccCodeLength = 6;
const kCccResendSeconds = 60;

class CccAccountError implements Exception {
  final String code;
  final String message;
  CccAccountError(this.code, this.message);

  @override
  String toString() => message;
}

/// What the sign-up / reset dialog hands back so the login dialog can sign in.
class CccCredentials {
  final String email;
  final String password;
  CccCredentials(this.email, this.password);
}

/// Whether [email] looks like a bare e-mail address the server will accept.
bool cccIsValidEmail(String email) {
  final e = email.trim();
  return e.length <= 64 && RegExp(r'^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$').hasMatch(e);
}

/// Whether [password] has an acceptable length.
bool cccIsValidPassword(String password) =>
    password.length >= kCccPasswordMinLength &&
    password.length <= kCccPasswordMaxLength;

/// Returns null when [email] looks like an address, else a translated message.
String? cccValidateEmail(String email) =>
    cccIsValidEmail(email) ? null : translate('Invalid email address');

/// Returns null when [password] has an acceptable length.
String? cccValidatePassword(String password) => cccIsValidPassword(password)
    ? null
    : translate('Password must be 8 to 32 characters');

class CccAccount {
  static Future<void>? _binding;
  static Timer? _keeper;

  static bool _preferChinese() {
    var lang = bind.mainGetLocalOption(key: kCommConfKeyLang).toLowerCase();
    if (lang.isEmpty || lang == 'default') {
      lang = localeName.toLowerCase();
    }
    return lang.startsWith('zh') || lang == 'cn' || lang == 'tw';
  }

  /// Decodes an answer of the account server. Throws [CccAccountError] for anything
  /// that is not a success.
  static Map<String, dynamic> parseResponse(int statusCode, String body) {
    Map<String, dynamic> data = {};
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) data = decoded;
    } catch (_) {}
    if (statusCode != 200 || data['error'] != null) {
      final code = (data['error'] ?? 'HTTP_$statusCode').toString();
      final message = (data['message'] ?? data['error'] ?? 'HTTP $statusCode')
          .toString();
      throw CccAccountError(code, message);
    }
    return data;
  }

  static Future<Map<String, dynamic>> _post(
      String path, Map<String, dynamic> body,
      {String? token}) async {
    final url = (await bind.mainGetApiServer()).trim();
    if (url.isEmpty) {
      throw CccAccountError('NO_SERVER', translate('network_error_tip'));
    }
    final headers = {
      'Content-Type': 'application/json',
      'Accept-Language': _preferChinese() ? 'zh-CN' : 'en',
    };
    if (token != null) {
      headers['Authorization'] = 'Bearer $token';
    }
    final http.Response resp;
    try {
      resp = await http.post(Uri.parse('$url/api/ccc/$path'),
          headers: headers, body: jsonEncode(body));
    } catch (e) {
      throw CccAccountError('NETWORK', translate('network_error_tip'));
    }
    return parseResponse(resp.statusCode, decode_http_response(resp));
  }

  /// The devices signed in to the current account, as the account server lists
  /// them. Empty when nobody is signed in.
  static Future<List<dynamic>> devices() async {
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token.isEmpty) return [];
    final url = (await bind.mainGetApiServer()).trim();
    if (url.isEmpty) {
      throw CccAccountError('NO_SERVER', translate('network_error_tip'));
    }
    final http.Response resp;
    try {
      resp = await http.get(Uri.parse('$url/api/ccc/devices'), headers: {
        'Accept-Language': _preferChinese() ? 'zh-CN' : 'en',
        'Authorization': 'Bearer $token',
      });
    } catch (e) {
      throw CccAccountError('NETWORK', translate('network_error_tip'));
    }
    final list =
        parseResponse(resp.statusCode, decode_http_response(resp))['data'];
    return list is List ? list : [];
  }

  static Future<void> sendEmailCode(String email, String scene) async {
    await _post('email/code', {'email': email.trim(), 'scene': scene});
  }

  static Future<void> register(
      String email, String code, String password) async {
    await _post('register',
        {'email': email.trim(), 'code': code.trim(), 'password': password});
  }

  static Future<void> resetPassword(
      String email, String code, String password) async {
    await _post('password/reset',
        {'email': email.trim(), 'code': code.trim(), 'password': password});
  }

  /// Tells the account server that this device is signed in, and stores the secret
  /// it answers with where the remote-control service can read it.
  static Future<void> bindDevice({String? token}) {
    if (isWeb) return Future.value();
    final running = _binding;
    if (running != null) return running;
    final f = _bindDevice(token).whenComplete(() => _binding = null);
    _binding = f;
    return f;
  }

  static Future<void> _bindDevice(String? token) async {
    try {
      final t = token ?? bind.mainGetLocalOption(key: 'access_token');
      if (t.isEmpty) return;
      final current = await bind.mainGetOption(key: kCccOptionDeviceSecret);
      // A phone only reports its system information while it shares its
      // screen, so say here what it is: the list can then show it by name.
      var info = const <String, dynamic>{};
      try {
        info = jsonDecode(bind.mainGetLoginDeviceInfo());
      } catch (_) {}
      final data = await _post(
          'device/bind',
          {
            'id': await bind.mainGetMyId(),
            'uuid': await bind.mainGetUuid(),
            'secret': current,
            'name': (info['name'] ?? '').toString(),
            'os': (info['os'] ?? '').toString(),
          },
          token: t);
      final secret = (data['secret'] ?? '').toString();
      if (secret.isNotEmpty && secret != current) {
        await bind.mainSetOption(key: kCccOptionDeviceSecret, value: secret);
      }
      _startKeeper();
    } catch (e) {
      debugPrint('ccc: bind device failed: $e');
    }
  }

  /// The secret lives with the background service. When that service was not
  /// running while we signed in, it has no secret: notice that and bind again.
  static void _startKeeper() {
    if (_keeper != null) return;
    _keeper = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (bind.mainGetLocalOption(key: 'access_token').isEmpty) return;
      final secret = await bind.mainGetOption(key: kCccOptionDeviceSecret);
      if (secret.isEmpty) {
        await bindDevice();
      }
    });
  }

  /// Called before signing out, while the login token is still there.
  static Future<void> unbindDevice() async {
    if (isWeb) return;
    try {
      final token = bind.mainGetLocalOption(key: 'access_token');
      final secret = await bind.mainGetOption(key: kCccOptionDeviceSecret);
      if (token.isEmpty || secret.isEmpty) return;
      await _post('device/unbind',
              {'id': await bind.mainGetMyId(), 'secret': secret},
              token: token)
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('ccc: unbind device failed: $e');
    }
  }

  /// Forgets the secret; the device no longer accepts the account's tickets.
  static Future<void> clearDeviceSecret() async {
    if (isWeb) return;
    _keeper?.cancel();
    _keeper = null;
    try {
      final secret = await bind.mainGetOption(key: kCccOptionDeviceSecret);
      if (secret.isNotEmpty) {
        await bind.mainSetOption(key: kCccOptionDeviceSecret, value: '');
      }
    } catch (e) {
      debugPrint('ccc: clear device secret failed: $e');
    }
  }
}

/// "Register account" and "Forgot password" below the login form.
class CccAccountLinks extends StatelessWidget {
  final bool enabled;
  final void Function(CccCredentials credentials) onDone;
  const CccAccountLinks({Key? key, required this.onDone, this.enabled = true})
      : super(key: key);

  Future<void> _open(bool reset) async {
    final res = await cccAccountDialog(reset: reset);
    if (res != null) onDone(res);
  }

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.primary);
    // A Wrap: on a narrow phone the two do not fit on one line in every language.
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 16,
      children: [
        TextButton(
          style: style,
          onPressed: enabled ? () => _open(false) : null,
          child: Text(translate('Register account')),
        ),
        TextButton(
          style: style,
          onPressed: enabled ? () => _open(true) : null,
          child: Text(translate('Forgot password')),
        ),
      ],
    ).marginOnly(top: 6);
  }
}

/// Sign up with an e-mail code, or with [reset] set a new password.
/// Returns the credentials to sign in with, or null when the user gave up.
Future<CccCredentials?> cccAccountDialog({bool reset = false}) async {
  final email = TextEditingController();
  final code = TextEditingController();
  final password = TextEditingController();
  final confirm = TextEditingController();
  final scene = reset ? kCccSceneReset : kCccSceneRegister;

  String? emailMsg;
  String? codeMsg;
  String? passwordMsg;
  String? confirmMsg;
  String? infoMsg;
  var isSending = false;
  var isSubmitting = false;
  var countdown = 0;
  var closed = false;
  Timer? timer;

  final res = await gFFI.dialogManager.show<CccCredentials>(
      (setState, close, context) {
    void safeSetState(VoidCallback fn) {
      if (!closed) setState(fn);
    }

    void onClose([CccCredentials? value]) {
      closed = true;
      timer?.cancel();
      close(value);
    }

    Future<void> onSend() async {
      if (isSending || countdown > 0) return;
      final err = cccValidateEmail(email.text);
      if (err != null) {
        safeSetState(() => emailMsg = err);
        return;
      }
      safeSetState(() {
        isSending = true;
        emailMsg = null;
        infoMsg = null;
      });
      try {
        await CccAccount.sendEmailCode(email.text, scene);
        safeSetState(() {
          infoMsg =
              translate('Verification code sent, please check your mailbox');
          countdown = kCccResendSeconds;
        });
        timer?.cancel();
        timer = Timer.periodic(const Duration(seconds: 1), (t) {
          if (closed || countdown <= 1) {
            t.cancel();
            safeSetState(() => countdown = 0);
          } else {
            safeSetState(() => countdown -= 1);
          }
        });
      } on CccAccountError catch (e) {
        safeSetState(() => emailMsg = e.message);
      } catch (e) {
        safeSetState(() => emailMsg = e.toString());
      } finally {
        safeSetState(() => isSending = false);
      }
    }

    Future<void> onSubmit() async {
      if (isSubmitting) return;
      final e1 = cccValidateEmail(email.text);
      final e2 = code.text.trim().length == kCccCodeLength
          ? null
          : translate('Email verification code must be 6 characters.');
      final e3 = cccValidatePassword(password.text);
      final e4 = password.text == confirm.text
          ? null
          : translate('The confirmation is not identical.');
      if (e1 != null || e2 != null || e3 != null || e4 != null) {
        safeSetState(() {
          emailMsg = e1;
          codeMsg = e2;
          passwordMsg = e3;
          confirmMsg = e4;
        });
        return;
      }
      safeSetState(() {
        isSubmitting = true;
        emailMsg = codeMsg = passwordMsg = confirmMsg = infoMsg = null;
      });
      try {
        if (reset) {
          await CccAccount.resetPassword(email.text, code.text, password.text);
        } else {
          await CccAccount.register(email.text, code.text, password.text);
        }
        showToast(translate(reset
            ? 'Password has been reset, please log in again'
            : 'Registration successful'));
        onClose(CccCredentials(email.text.trim().toLowerCase(), password.text));
        return;
      } on CccAccountError catch (e) {
        safeSetState(() {
          if (e.code.startsWith('CODE_')) {
            codeMsg = e.message;
          } else if (e.code.startsWith('PASSWORD_')) {
            passwordMsg = e.message;
          } else {
            emailMsg = e.message;
          }
        });
      } catch (e) {
        safeSetState(() => emailMsg = e.toString());
      }
      safeSetState(() => isSubmitting = false);
    }

    final sendLabel =
        countdown > 0 ? '${countdown}s' : translate('Send code');

    return CustomAlertDialog(
      title: Text(translate(reset ? 'Reset password' : 'Register account')),
      contentBoxConstraints: const BoxConstraints(minWidth: 400),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          DialogTextField(
            title: translate('Email'),
            controller: email,
            prefixIcon: const Icon(Icons.email_outlined),
            keyboardType: TextInputType.emailAddress,
            maxLength: 64,
            errorText: emailMsg,
            helperText: infoMsg,
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: DialogTextField(
                  title: translate('Verification code'),
                  controller: code,
                  prefixIcon: const Icon(Icons.pin_outlined),
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(kCccCodeLength),
                  ],
                  errorText: codeMsg,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 44,
                child: OutlinedButton(
                  onPressed:
                      isSending || countdown > 0 || isSubmitting ? null : onSend,
                  child: Text(sendLabel),
                ),
              ).marginOnly(top: 10),
            ],
          ),
          PasswordWidget(
            controller: password,
            autoFocus: false,
            title: reset ? 'New password' : DialogTextField.kPasswordTitle,
            maxLength: kCccPasswordMaxLength,
            errorText: passwordMsg,
          ),
          PasswordWidget(
            controller: confirm,
            autoFocus: false,
            title: 'Confirm password',
            maxLength: kCccPasswordMaxLength,
            errorText: confirmMsg,
          ),
          // NOT use Offstage to wrap LinearProgressIndicator
          if (isSubmitting || isSending) const LinearProgressIndicator(),
        ],
      ),
      actions: [
        dialogButton('Cancel', onPressed: onClose, isOutline: true),
        dialogButton(reset ? 'Reset password' : 'Register account',
            onPressed: isSubmitting ? null : onSubmit),
      ],
      onCancel: onClose,
      onSubmit: onSubmit,
    );
  });
  closed = true;
  timer?.cancel();
  return res;
}
