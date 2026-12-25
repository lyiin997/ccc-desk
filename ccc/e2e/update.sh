#!/usr/bin/env bash
# End-to-end test of the in-app update: a phone with one build installed finds
# a newer build on the server, downloads it, and installs it through the system
# installer, all from inside the app.
#
# The "newer build" is the same apk with the next build number written into it.
# Both are signed here with a key made for this run, the newer one by the very
# script the real server uses (ccc/app-update/publish.sh).
#
# Expects: emulator A booted, the apk of the release as app.apk in the working
# folder, the sandbox account server running (see ../../.github/workflows/ccc-e2e.yml),
# and in the environment
#   KEY        public key of the sandbox ID server
#   ID_HOST    address of the sandbox ID server
#   E2E_OUT    folder for screenshots and logs
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
A=${A:-emulator-5554}
PKG=com.cccwms.remote
ABI=x86_64
: "${KEY:?}" "${ID_HOST:?}" "${E2E_OUT:?}"
mkdir -p "$E2E_OUT"
tmp=${RUNNER_TEMP:-/tmp}
APK_FILE=${APK_FILE:-app.apk}
API_DIR=${API_DIR:-$tmp/sandbox/api}
API_URL=${API_URL:-http://127.0.0.1:21114}
www=$API_DIR/resources/public/upload/ccc-app/android
work=$tmp/update
asset=assets/flutter_assets/assets/ccc_build.json

ui() { python3 "$here/ui.py" "$@"; }
note() { echo "$(date +%H:%M:%S) $*" | tee -a "$E2E_OUT/steps.log"; }
finish() {
  ui "$A" shot update-end
  adb -s "$A" logcat -d >"$E2E_OUT/logcat-update.txt" 2>/dev/null
  cp "$www"/*.json "$E2E_OUT/" 2>/dev/null
}
fail() {
  note "FAILED: $*"
  echo "::error title=CCC update::$*"
  finish
  exit 1
}
number() { sed -n -E 's/.*"build" *: *([0-9]+).*/\1/p'; }
# The build number inside the apk that is installed on the phone.
installed() {
  local path
  path=$(adb -s "$A" shell pm path "$PKG" | tr -d '\r' | sed -n 's/^package://p' | head -1)
  [ -n "$path" ] || return
  rm -f "$work/installed.apk"
  adb -s "$A" pull "$path" "$work/installed.apk" >/dev/null 2>&1 || return
  unzip -p "$work/installed.apk" "$asset" 2>/dev/null | number
}

rm -rf "$work"
mkdir -p "$work"

note "update: two builds, signed with a key made for this test"
sdk=${ANDROID_HOME:-/usr/local/lib/android/sdk}
bt=$(ls -d "$sdk"/build-tools/* 2>/dev/null | sort -V | tail -1)
[ -x "$bt/apksigner" ] && [ -x "$bt/zipalign" ] || fail "no Android build tools in $sdk"
old=$(unzip -p "$APK_FILE" "$asset" 2>/dev/null | number)
[ -n "$old" ] || fail "the apk has no build number: it was built before the in-app update"
new=$((old + 1))
head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' >"$work/key.pass"
keytool -genkeypair -keystore "$work/key.p12" -storetype PKCS12 -storepass:file "$work/key.pass" \
  -alias ccc -keyalg RSA -keysize 2048 -validity 30 -dname "CN=CCC end-to-end test" >/dev/null 2>&1 ||
  fail "could not make a key"
"$bt/apksigner" sign --ks "$work/key.p12" --ks-pass "file:$work/key.pass" --out "$work/old.apk" "$APK_FILE" ||
  fail "could not sign the installed build"
# the newer build: the same apk with the next number in it
cp "$APK_FILE" "$work/next.apk"
mkdir -p "$work/x/$(dirname "$asset")"
printf '{"build": %s, "version": "1.5.5", "time": "the next build", "commit": "e2e"}\n' "$new" >"$work/x/$asset"
(cd "$work/x" && zip -q "$work/next.apk" "$asset") || fail "could not write the next build number"
"$bt/zipalign" -f -p 4 "$work/next.apk" "$work/next-aligned.apk" || fail "zipalign failed"
rm -rf "$www" "$(dirname "$www")/windows"
publish() {
  CCC_UPDATE_WWW=$www CCC_UPDATE_KEYSTORE=$work/key.p12 CCC_UPDATE_KEYPASS_FILE=$work/key.pass \
    CCC_UPDATE_APKSIGNER=$bt/apksigner CCC_UPDATE_STATE=$work/state \
    bash "$here/../app-update/publish.sh" "$@" 2>&1 | tee -a "$E2E_OUT/steps.log"
  return "${PIPESTATUS[0]}"
}
publish sign "$work/next-aligned.apk" "$ABI"
served=$(curl -fsS "$API_URL/upload/ccc-app/android/$ABI.json" | number)
[ "$served" = "$new" ] || fail "the account server does not serve build $new (it says: ${served:-nothing})"

# The Windows installer is published as it is, but only when it matches what
# the build said about it.
head -c 4096 /dev/urandom >"$work/win.exe"
describe() {
  printf '{"build": %s, "version": "1.5.5", "time": "t", "commit": "e2e", "size": %s, "sha256": "%s"}\n' \
    "$1" "$(stat -c %s "$work/win.exe")" "$2" >"$work/win.exe.json"
}
describe "$new" "$(sha256sum "$work/win.exe" | cut -d' ' -f1)"
publish copy "$work/win.exe" "$work/win.exe.json" x86_64 || fail "could not publish a Windows installer"
win=$(curl -fsS "$API_URL/upload/ccc-app/windows/x86_64.json")
[ "$(echo "$win" | number)" = "$new" ] || fail "the account server does not serve the Windows build $new"
curl -fsS "$API_URL/upload/ccc-app/windows/CCC-$new-x86_64.exe" | cmp -s - "$work/win.exe" ||
  fail "the Windows installer on the account server is not the one that was published"
describe "$((new + 1))" "$(printf '%064d' 0)"
publish copy "$work/win.exe" "$work/win.exe.json" x86_64 &&
  fail "a Windows installer that does not match its description was published"
[ "$(curl -fsS "$API_URL/upload/ccc-app/windows/x86_64.json" | number)" = "$new" ] ||
  fail "a refused Windows installer changed what the server offers"
note "update: the Windows installer is published only when it matches its description"
note "update: build $old goes on the phone, the server has build $new"

note "phone: install build $old"
adb -s "$A" root >/dev/null
sleep 3
adb -s "$A" wait-for-device
adb -s "$A" shell settings put global window_animation_scale 0
adb -s "$A" shell settings put global transition_animation_scale 0
adb -s "$A" shell settings put global animator_duration_scale 0
adb -s "$A" uninstall "$PKG" >/dev/null 2>&1
adb -s "$A" install "$work/old.apk" >/dev/null || fail "could not install build $old"
[ "$(installed)" = "$old" ] || fail "the phone does not have build $old"
# once, so that the app makes its folders; then point it at the sandbox
dir=/data/data/$PKG/app_flutter
adb -s "$A" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
for i in $(seq 1 20); do
  sleep 3
  adb -s "$A" shell "test -s $dir/CCC2.toml" && break
done
adb -s "$A" shell am force-stop "$PKG"
sleep 2
printf "[options]\ncustom-rendezvous-server = '%s'\nrelay-server = '%s'\napi-server = 'http://10.0.2.2:21114'\nkey = '%s'\n" "$ID_HOST" "$ID_HOST" "$KEY" >"$work/CCC2.toml"
adb -s "$A" push "$work/CCC2.toml" /data/local/tmp/CCC2.toml >/dev/null
adb -s "$A" shell "cp /data/local/tmp/CCC2.toml $dir/CCC2.toml && chown \$(stat -c %u:%g $dir) $dir/CCC2.toml && chmod 600 $dir/CCC2.toml && restorecon $dir/CCC2.toml"
adb -s "$A" shell "test -s $dir/CCC2.toml" || fail "could not write the sandbox settings on the phone"
rm -f "$work/CCC2.toml"
adb -s "$A" shell rm -rf "/data/data/$PKG/cache/ccc-update"
adb -s "$A" logcat -c

note "phone: start the app and wait for it to offer the update"
adb -s "$A" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
offered=
for i in $(seq 1 40); do
  sleep 3
  if ui "$A" has 'The new version is ready to install'; then
    offered=yes
    break
  fi
  # on mobile data the app asks before it downloads
  ui "$A" has '^Download$' && ui "$A" tap '^Download$' 3
done
ui "$A" shot update-offered >/dev/null
[ -n "$offered" ] || fail "the app did not offer the update"
got=$(adb -s "$A" shell "ls -l /data/data/$PKG/cache/ccc-update/" | tr -d '\r' | grep -c "CCC-$new.apk$")
[ "$got" = 1 ] || fail "the downloaded apk is not where it should be"
note "phone: the app downloaded build $new and asks to install it"

ui "$A" tap '^Install$' 10 || fail "no Install button"
# The system installer: once, allow this app to install apps; then confirm.
opened=
for i in $(seq 1 60); do
  sleep 2
  # still our own page
  ui "$A" has 'ready to install' && continue
  if ui "$A" has '(?i)allow from this source'; then
    ui "$A" shot update-allow >/dev/null
    ui "$A" tap '(?i)allow from this source' 3
    sleep 1
    adb -s "$A" shell input keyevent 4
  elif ui "$A" has '(?i)^settings$'; then
    ui "$A" shot update-unknown-source >/dev/null
    ui "$A" tap '(?i)^settings$' 3
  elif ui "$A" has '(?i)^(update|install)$'; then
    ui "$A" shot update-confirm >/dev/null
    ui "$A" tap '(?i)^(update|install)$' 3
  elif ui "$A" has '(?i)^open$'; then
    ui "$A" shot update-installed >/dev/null
    ui "$A" tap '(?i)^open$' 3
    opened=yes
    break
  fi
done
now=
for i in $(seq 1 20); do
  now=$(installed)
  [ "$now" = "$new" ] && break
  sleep 3
done
[ "$now" = "$new" ] || fail "after the installer the phone has build ${now:-none}, not $new"
note "phone: build $new is installed"
[ -n "$opened" ] || adb -s "$A" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1

# The new build runs, offers nothing more and throws the download away.
quiet=
for i in $(seq 1 20); do
  sleep 3
  left=$(adb -s "$A" shell "ls /data/data/$PKG/cache/ccc-update/ 2>/dev/null" | tr -d '\r' | grep -c apk)
  if [ "$left" = 0 ] && adb -s "$A" shell pidof "$PKG" >/dev/null && ! ui "$A" has 'ready to install|New version available'; then
    quiet=yes
    break
  fi
done
ui "$A" shot update-after >/dev/null
[ -n "$quiet" ] || fail "the new build does not run quietly (downloads left: ${left:-?})"
adb -s "$A" shell "test -s $dir/CCC2.toml" || fail "the settings of the app did not survive the update"

finish
note "PASSED: the app updated itself from build $old to build $new"
echo "::notice title=CCC update::passed: the app found, downloaded and installed the newer build by itself"
