#!/usr/bin/env bash
# Turns a checkout of upstream RustDesk into the CCC client: app name, icons and the
# self-hosted server baked in. Run once from the repository root, right after checkout
# (the build workflow does this); the upstream sources themselves stay untouched in git.
set -euo pipefail

APP_NAME="CCC"
APP_DESC="CCC Remote Desktop"
COMPANY="CCC"
ANDROID_APP_ID="com.cccwms.remote"
ID_SERVER="8.210.136.29"
PUB_KEY="um6Y9mutwfFwE4NOnKjGBphsjkrZ9ISVMYsZV+o+6DU="
API_SERVER="https://rd.cccwms.com"

cd "$(dirname "$0")/.."

# rep FILE FROM TO: literal replacement that fails loudly when upstream moved the text.
rep() {
  local file=$1 from to
  if ! grep -qF -- "$2" "$file"; then
    echo "brand.sh: text not found in $file: $2" >&2
    exit 1
  fi
  from=$(printf '%s' "$2" | sed -e 's/[][\\.*^$/]/\\&/g')
  to=$(printf '%s' "$3" | sed -e 's/[\\/&]/\\&/g')
  sed -i -e "s/$from/$to/g" "$file"
}

# --- name, built-in server, key, API server
CFG=libs/hbb_common/src/config.rs
rep "$CFG" 'pub static ref APP_NAME: RwLock<String> = RwLock::new("RustDesk".to_owned());' \
           "pub static ref APP_NAME: RwLock<String> = RwLock::new(\"$APP_NAME\".to_owned());"
rep "$CFG" '&["rs-ny.rustdesk.com"]' "&[\"$ID_SERVER\"]"
rep "$CFG" 'OeVuKk5nlHiXp+APNn0Y3pC1Iwpwn44JGqrQCsWqmBw=' "$PUB_KEY"
rep src/common.rs '"https://admin.rustdesk.com".to_owned()' "\"$API_SERVER\".to_owned()"
# The built-in server is ours, so the "public server" limits and the set-up-your-own-server tip do not apply.
rep src/common.rs 'crate::get_custom_rendezvous_server(get_option("custom-rendezvous-server")).is_empty()' 'false'

# --- Windows file properties (the copyright line of the upstream authors is kept)
for f in Cargo.toml libs/portable/Cargo.toml; do
  rep "$f" 'description = "RustDesk Remote Desktop"' "description = \"$APP_DESC\""
  rep "$f" 'ProductName = "RustDesk"' "ProductName = \"$APP_NAME\""
  rep "$f" 'FileDescription = "RustDesk Remote Desktop"' "FileDescription = \"$APP_DESC\""
done
rep libs/portable/src/main.rs 'const APP_PREFIX: &str = "rustdesk";' 'const APP_PREFIX: &str = "ccc";'
RC=flutter/windows/runner/Runner.rc
rep "$RC" 'VALUE "CompanyName", "Purslane Tech Pte. Ltd."' "VALUE \"CompanyName\", \"$COMPANY\""
rep "$RC" 'VALUE "FileDescription", "RustDesk Remote Desktop"' "VALUE \"FileDescription\", \"$APP_DESC\""
rep "$RC" 'VALUE "ProductName", "RustDesk"' "VALUE \"ProductName\", \"$APP_NAME\""

# --- Android: its own application id (installs beside the stock app), label, launcher icon
AND=flutter/android/app
rep "$AND/build.gradle" 'applicationId "com.carriez.flutter_hbb"' "applicationId \"$ANDROID_APP_ID\""
rep "$AND/src/main/AndroidManifest.xml" 'android:label="RustDesk"' "android:label=\"$APP_NAME\""
rep "$AND/src/main/AndroidManifest.xml" 'android:label="RustDesk Input"' "android:label=\"$APP_NAME Input\""
rep "$AND/src/main/res/values/strings.xml" 'RustDesk' "$APP_NAME"
BG=$(tr -d '\r\n' < ccc/assets/android-bg-color.txt)
rep "$AND/src/main/res/values/ic_launcher_background.xml" '#ffffff' "$BG"
for f in ic_launcher.xml ic_launcher_round.xml; do
  # the foreground is a full-colour logo, which is no use as a themed (monochrome) icon
  rep "$AND/src/main/res/mipmap-anydpi-v26/$f" '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>' ''
done

# --- icons
cp -r ccc/assets/res/. res/
cp -r ccc/assets/flutter/. flutter/

# --- the number of this build, for the in-app update of the Android app
# (flutter/lib/models/ccc_update.dart, ccc/app-update). Minutes from 2026 to the
# commit: it grows with every commit and is the same for every apk of one commit.
if [ -z "${CCC_BUILD:-}" ]; then
  CCC_BUILD=$(( ($(git log -1 --format=%ct) - 1767225600) / 60 ))
fi
case "$CCC_BUILD" in
  '' | *[!0-9]*)
    echo "brand.sh: no build number: $CCC_BUILD" >&2
    exit 1
    ;;
esac
CCC_VERSION=$(sed -n -E 's/^version: *([0-9.]+).*/\1/p' flutter/pubspec.yaml | head -1)
# Beijing time of the commit. Not with TZ=Asia/Shanghai: git on the Windows
# runner does not know the name and answers in UTC.
ccc_at=$(( $(git log -1 --format=%ct) + 8 * 3600 ))
CCC_TIME=$(date -u -d "@$ccc_at" '+%Y-%m-%d %H:%M' 2>/dev/null || date -u -r "$ccc_at" '+%Y-%m-%d %H:%M')
printf '{"build": %s, "version": "%s", "time": "%s", "commit": "%s"}\n' \
  "$CCC_BUILD" "$CCC_VERSION" "$CCC_TIME" "$(git rev-parse --short HEAD)" >flutter/assets/ccc_build.json
# Android refuses an apk with a lower version code than the installed one
rep "$AND/build.gradle" 'versionCode flutterVersionCode.toInteger()' "versionCode $CCC_BUILD"

echo "brand.sh: applied $APP_NAME branding (server $ID_SERVER, api $API_SERVER, build $CCC_BUILD)"
