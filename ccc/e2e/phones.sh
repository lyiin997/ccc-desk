#!/usr/bin/env bash
# End-to-end test with two Android emulators signed in to one account.
#
# Phone B turns on "Allow remote control of this device"; phone A then opens B from
# "My devices" and must get in without being asked for a password.
#
# Expects: both emulators booted with the apk installed, the sandbox servers running on
# this machine (see ../../.github/workflows/ccc-e2e.yml), and in the environment
#   KEY        public key of the sandbox ID server
#   SANDBOX    folder of the sandbox account server (account.env, runtime/log.txt)
#   E2E_OUT    folder for screenshots and logs
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
A=${A:-emulator-5554}
B=${B:-emulator-5556}
PKG=com.cccwms.remote
: "${KEY:?}" "${SANDBOX:?}" "${E2E_OUT:?}"
# where the phones find the ID and relay server (10.0.2.2 is the host as an emulator sees it)
ID_HOST="${ID_HOST:-10.0.2.2}"
mkdir -p "$E2E_OUT"
# shellcheck disable=SC1091
. "$SANDBOX/account.env"

ui() { python3 "$here/ui.py" "$@"; }
note() { echo "$(date +%H:%M:%S) $*" | tee -a "$E2E_OUT/steps.log"; }

finish() {
  for s in "$A" "$B"; do
    ui "$s" shot end
    adb -s "$s" logcat -d >"$E2E_OUT/logcat-${s#emulator-}.txt" 2>/dev/null
    # the app writes its own log to files
    adb -s "$s" shell "cd / && tar -cf /data/local/tmp/ccc-logs.tar \$(find data/media/0/Android/media data/media/0/Android/data/$PKG data/data/$PKG -type f \\( -name '*.log' -o -path '*/Logs/*' \\) 2>/dev/null)" >/dev/null 2>&1
    adb -s "$s" pull /data/local/tmp/ccc-logs.tar "$E2E_OUT/applog-${s#emulator-}.tar" >/dev/null 2>&1
  done
  cp "$SANDBOX/runtime/log.txt" "$E2E_OUT/account-server.log" 2>/dev/null
  grep -h "ccc: " "$E2E_OUT/account-server.log" | sed -E 's/ \(github.*//' | tee -a "$E2E_OUT/steps.log"
}
fail() {
  note "FAILED: $*"
  echo "::error title=CCC end-to-end::$*"
  finish
  exit 1
}

# Before a phone is pointed at the sandbox it talks to the real servers. Does
# the app's own HTTPS client, the one that fetches the password-free ticket, get
# an answer from the real account server on a phone? A made-up account must be
# turned down by the server rather than fail to connect. One refused login is
# all the real server sees of this. Recorded for reading; it never fails the run.
probe_production() {
  local s=$1 dir=/data/data/$PKG/app_flutter
  adb -s "$s" root >/dev/null
  sleep 3
  adb -s "$s" wait-for-device
  adb -s "$s" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 20
  adb -s "$s" shell am force-stop "$PKG"
  sleep 2
  printf "[options]\nenable-flutter-http-on-rust = 'Y'\n" >"$E2E_OUT/CCC_local.toml"
  adb -s "$s" push "$E2E_OUT/CCC_local.toml" /data/local/tmp/CCC_local.toml >/dev/null
  adb -s "$s" shell "cp /data/local/tmp/CCC_local.toml $dir/CCC_local.toml && chown \$(stat -c %u:%g $dir) $dir/CCC_local.toml && chmod 600 $dir/CCC_local.toml && restorecon $dir/CCC_local.toml"
  adb -s "$s" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  if ui "$s" wait 'Not logged in' 90 && ui "$s" tap 'Not logged in' 10 && ui "$s" wait 'Register account' 20; then
    ui "$s" type 0 "nobody-$RANDOM@ccc.test"
    ui "$s" type 1 "not-a-password-$RANDOM"
    adb -s "$s" shell input keyevent 66
    sleep 4
    if ui "$s" has 'Register account'; then ui "$s" tap '^Login$' 5; fi
    sleep 8
    ui "$s" shot production-probe
    note "production probe: answer is in the production-probe screenshot"
  else
    note "production probe: the login dialog did not open"
  fi
  adb -s "$s" shell am force-stop "$PKG"
  sleep 2
}

# Points the app at the sandbox servers. The first start creates the app's folder.
configure() {
  local s=$1 dir=/data/data/$PKG/app_flutter
  adb -s "$s" root >/dev/null
  sleep 3
  adb -s "$s" wait-for-device
  adb -s "$s" shell settings put global window_animation_scale 0
  adb -s "$s" shell settings put global transition_animation_scale 0
  adb -s "$s" shell settings put global animator_duration_scale 0
  adb -s "$s" shell appops set "$PKG" SYSTEM_ALERT_WINDOW allow
  adb -s "$s" shell appops set "$PKG" PROJECT_MEDIA allow
  adb -s "$s" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 20
  ui "$s" shot first-start
  adb -s "$s" shell am force-stop "$PKG"
  sleep 2
  printf "[options]\ncustom-rendezvous-server = '%s'\nrelay-server = '%s'\napi-server = 'http://10.0.2.2:21114'\nkey = '%s'\n" "$ID_HOST" "$ID_HOST" "$KEY" >"$E2E_OUT/CCC2.toml"
  # The sandbox speaks plain HTTP, which the platform may refuse to the Dart client.
  printf "[options]\nenable-flutter-http-on-rust = 'Y'\n" >"$E2E_OUT/CCC_local.toml"
  for f in CCC2.toml CCC_local.toml; do
    adb -s "$s" push "$E2E_OUT/$f" /data/local/tmp/$f >/dev/null
    adb -s "$s" shell "cp /data/local/tmp/$f $dir/$f && chown \$(stat -c %u:%g $dir) $dir/$f && chmod 600 $dir/$f && restorecon $dir/$f"
  done
  adb -s "$s" shell "ls -la $dir" >"$E2E_OUT/appdir-${s#emulator-}.txt" 2>&1
  adb -s "$s" shell "test -s $dir/CCC2.toml && test -s $dir/CCC_local.toml" || fail "could not write the sandbox settings on $s"
  adb -s "$s" logcat -c
  adb -s "$s" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
}

login() {
  local s=$1
  ui "$s" wait 'Not logged in' 90 || return 1
  ui "$s" shot start
  ui "$s" tap 'Not logged in' 10 || return 1
  ui "$s" wait 'Register account' 20 || return 1
  ui "$s" shot login-dialog
  # the fields of the dialog carry no label in the tree; they come first, in order
  ui "$s" type 0 "$EMAIL" || return 1
  ui "$s" type 1 "$PASSWORD" || return 1
  ui "$s" shot login-filled
  adb -s "$s" shell input keyevent 66
  sleep 4
  if ui "$s" has 'Register account'; then
    ui "$s" shot login-still-open
    ui "$s" tap '^Login$' 5
  fi
  ui "$s" wait 'This device' 60 || return 1
  ui "$s" shot logged-in
}

# Turns on screen sharing and answers whatever the app and the system ask on the way.
share() {
  local s=$1 i
  ui "$s" tap 'Allow remote control of this device' 30 || return 1
  local quiet=0
  for i in $(seq 1 30); do
    sleep 2
    ui "$s" shot "share-$i"
    if ui "$s" tapany '(?i)^start now$' '(?i)^use this folder$' '(?i)^allow$' '^Choose folder$' ' storage$' '^OK$'; then
      quiet=0
    elif ui "$s" checked; then
      # on, and nothing left to answer
      quiet=$((quiet + 1))
      if [ "$quiet" -ge 2 ]; then note "$s shares its screen"; return 0; fi
    fi
  done
  return 1
}

note "phone A: ask the real account server something first"
probe_production "$A"

note "configure both phones"
configure "$A"
configure "$B"

note "phone B: sign in and allow remote control"
login "$B" || fail "phone B could not sign in"
share "$B" || fail "phone B could not turn on screen sharing"

note "phone A: sign in"
login "$A" || fail "phone A could not sign in"
seen_online=yes
ui "$A" wait 'Online' 60 --not 'This device' || seen_online=no
ui "$A" shot devices

note "phone A: open phone B from My devices (shown online: $seen_online)"
ui "$A" tap '(Online|Offline)  ' 5 --not 'This device' || fail "could not tap phone B in My devices"
for i in 1 2 3 4 5 6; do
  sleep 5
  ui "$A" shot "connect-$i"
  grep -q "ccc: ticket accepted" "$SANDBOX/runtime/log.txt" && break
done
ui "$B" shot controlled

grep -q "ccc: ticket for user" "$SANDBOX/runtime/log.txt" || fail "phone A did not ask the account server for a ticket"
grep -q "ccc: ticket accepted" "$SANDBOX/runtime/log.txt" || fail "phone B did not accept the ticket"
if ui "$A" has '(?i)password'; then fail "phone A was asked for a password"; fi
[ "$seen_online" = yes ] || fail "it connected, but My devices on phone A never showed phone B as online"

note "PASSED: phone A opened phone B without a password"
echo "::notice title=CCC end-to-end::passed: phone A opened phone B without a password"
finish
