#!/usr/bin/env bash
# Publishes the builds for the in-app update: the Android apk
# (flutter/lib/models/ccc_update.dart) and the Windows installer (src/ccc_update.rs).
#
#   publish.sh sign APK ABI         sign APK with our key and publish it as the latest for ABI
#   publish.sh copy EXE INFO ARCH   publish the Windows installer EXE, described by the file INFO
#   publish.sh sync                 fetch what the build published; publish what changed
#
# The build signs every apk with a throw-away key, and Android only installs an
# update that is signed like the app it replaces. So this script, on our own
# server, signs every apk again with the one key that never leaves the server.
#
# Settings come from the environment, or from the file `env` next to this script:
#   CCC_UPDATE_WWW           folder that the account server serves as
#                            /upload/ccc-app/android
#   CCC_UPDATE_KEYSTORE      PKCS12 keystore with the one key
#   CCC_UPDATE_KEYPASS_FILE  file with the password of the keystore
#   CCC_UPDATE_APKSIGNER     how to run apksigner, e.g. "java -jar apksigner.jar"
#   CCC_UPDATE_SOURCES       for `sync`: the apks, "ABI=URL ABI=URL ..."
#   CCC_UPDATE_WINDOWS       for `sync`: the installers, "ARCH=URL ...". Next to each
#                            the build publishes URL.json (ccc/app-update/describe.sh)
#   CCC_UPDATE_WWW_WINDOWS   folder served as /upload/ccc-app/windows; by default
#                            the folder "windows" next to CCC_UPDATE_WWW
set -euo pipefail

home=$(cd "$(dirname "$0")" && pwd)
if [ -f "$home/env" ]; then
  # shellcheck disable=SC1091
  . "$home/env"
fi
: "${CCC_UPDATE_WWW:?}" "${CCC_UPDATE_KEYSTORE:?}" "${CCC_UPDATE_KEYPASS_FILE:?}"
: "${CCC_UPDATE_APKSIGNER:=apksigner}"
: "${CCC_UPDATE_SOURCES:=}"
: "${CCC_UPDATE_WINDOWS:=}"
: "${CCC_UPDATE_WWW_WINDOWS:=$(dirname "$CCC_UPDATE_WWW")/windows}"
: "${CCC_UPDATE_STATE:=$home/state}"

say() { echo "$(date '+%F %T') $*"; }

# field JSON NAME: a number or string of a flat JSON object
field() {
  printf '%s' "$1" | tr -d '\n' |
    sed -n -E "s/.*\"$2\" *: *\"?([^\",}]*)\"?.*/\1/p" | sed -e 's/ *$//'
}

# Exit status 3: the apk was built before the in-app update and has no number.
sign() {
  local apk=$1 abi=$2 info build version time commit current out tmp sha size
  mkdir -p "$CCC_UPDATE_WWW"
  info=$(unzip -p "$apk" assets/flutter_assets/assets/ccc_build.json 2>/dev/null || true)
  build=$(field "$info" build)
  case "$build" in
    '' | *[!0-9]*)
      say "$abi: $apk has no build number"
      return 3
      ;;
  esac
  version=$(field "$info" version)
  time=$(field "$info" time)
  commit=$(field "$info" commit)
  current=$(field "$(cat "$CCC_UPDATE_WWW/$abi.json" 2>/dev/null || true)" build)
  if [ -n "$current" ] && [ "$build" -le "$current" ]; then
    say "$abi: build $build is not newer than the published build $current"
    return 0
  fi

  # Every step is checked by hand: `sync` calls this where "set -e" is off.
  out="$CCC_UPDATE_WWW/CCC-$build-$abi.apk"
  tmp=$(mktemp "$CCC_UPDATE_WWW/.signing.XXXXXX") || return 1
  # shellcheck disable=SC2086
  if ! $CCC_UPDATE_APKSIGNER sign --ks "$CCC_UPDATE_KEYSTORE" \
    --ks-pass "file:$CCC_UPDATE_KEYPASS_FILE" --out "$tmp" "$apk" ||
    ! $CCC_UPDATE_APKSIGNER verify "$tmp" >/dev/null 2>&1; then
    say "$abi: could not sign build $build"
    rm -f "$tmp" "$tmp.idsig"
    return 1
  fi
  rm -f "$tmp.idsig"
  chmod 644 "$tmp" && mv -f "$tmp" "$out" || return 1
  sha=$(sha256sum "$out" | cut -d' ' -f1)
  size=$(stat -c %s "$out")
  case "$sha" in
    ????????????????????????????????????????????????????????????????) ;;
    *) say "$abi: no checksum of $out"; return 1 ;;
  esac

  # the name without a number: for the first install, by hand
  ln -f "$out" "$CCC_UPDATE_WWW/CCC-$abi.apk" || return 1
  tmp=$(mktemp "$CCC_UPDATE_WWW/.json.XXXXXX") || return 1
  printf '{"build": %s, "version": "%s", "time": "%s", "commit": "%s", "file": "%s", "size": %s, "sha256": "%s"}\n' \
    "$build" "$version" "$time" "$commit" "CCC-$build-$abi.apk" "$size" "$sha" >"$tmp"
  chmod 644 "$tmp" && mv -f "$tmp" "$CCC_UPDATE_WWW/$abi.json" || return 1
  # a phone may still be downloading the one before
  ls -1t "$CCC_UPDATE_WWW"/CCC-[0-9]*-"$abi".apk 2>/dev/null | tail -n +3 | xargs -r rm -f
  say "$abi: published build $build ($version, $time), $size bytes"
}

# The Windows installer needs no signing: it is published as it is, once it
# matches what the build said about it.
# Exit status 4: it does not match (the build is still uploading); try again.
copy() {
  local exe=$1 info arch=$3 www=$CCC_UPDATE_WWW_WINDOWS build version time commit size sha current out tmp
  info=$(cat "$2" 2>/dev/null || true)
  build=$(field "$info" build)
  size=$(field "$info" size)
  sha=$(field "$info" sha256)
  case "$build$size" in
    '' | *[!0-9]*)
      say "windows $arch: the description has no build number or size"
      return 3
      ;;
  esac
  if [ "$(stat -c %s "$exe")" != "$size" ] || [ "$(sha256sum "$exe" | cut -d' ' -f1)" != "$sha" ]; then
    say "windows $arch: the installer does not match its description"
    return 4
  fi
  version=$(field "$info" version)
  time=$(field "$info" time)
  commit=$(field "$info" commit)
  mkdir -p "$www" || return 1
  current=$(field "$(cat "$www/$arch.json" 2>/dev/null || true)" build)
  if [ -n "$current" ] && [ "$build" -le "$current" ]; then
    say "windows $arch: build $build is not newer than the published build $current"
    return 0
  fi
  out="$www/CCC-$build-$arch.exe"
  tmp=$(mktemp "$www/.copy.XXXXXX") || return 1
  cp "$exe" "$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$out" || return 1
  ln -f "$out" "$www/CCC-$arch.exe" || return 1
  tmp=$(mktemp "$www/.json.XXXXXX") || return 1
  printf '{"build": %s, "version": "%s", "time": "%s", "commit": "%s", "file": "%s", "size": %s, "sha256": "%s"}\n' \
    "$build" "$version" "$time" "$commit" "CCC-$build-$arch.exe" "$size" "$sha" >"$tmp"
  chmod 644 "$tmp" && mv -f "$tmp" "$www/$arch.json" || return 1
  ls -1t "$www"/CCC-[0-9]*-"$arch".exe 2>/dev/null | tail -n +3 | xargs -r rm -f
  say "windows $arch: published build $build ($version, $time), $size bytes"
}

# What the last answer after the redirects says about a file; nothing when it
# is not there (while the build replaces a file, it is gone for a moment).
head_of() {
  { curl -fsSIL --max-time 60 "$1" 2>/dev/null || true; } | tr -d '\r' |
    awk 'tolower($1)=="last-modified:"{m=$0} tolower($1)=="content-length:"{l=$0} END{if (m != "") print m " " l}'
}

sync() {
  local pair abi url seen now tmp status
  mkdir -p "$CCC_UPDATE_STATE"
  exec 9>"$CCC_UPDATE_STATE/lock"
  flock -n 9 || { say "another run is at work"; return 0; }
  for pair in $CCC_UPDATE_WINDOWS; do
    abi=${pair%%=*}
    url=${pair#*=}
    now="$(head_of "$url") $(head_of "$url.json")"
    seen="$CCC_UPDATE_STATE/windows-$abi.seen"
    [ -f "$seen" ] && [ "$(cat "$seen")" = "$now" ] && continue
    tmp="$CCC_UPDATE_STATE/windows-$abi"
    if ! curl -fsSL --max-time 60 -o "$tmp.json" "$url.json" 2>/dev/null; then
      # built before the in-app update, or the build is uploading
      rm -f "$tmp.json"
      continue
    fi
    if ! curl -fsSL --max-time 1200 -o "$tmp.exe" "$url"; then
      say "windows $abi: the download failed"
      rm -f "$tmp.exe" "$tmp.json"
      continue
    fi
    status=0
    copy "$tmp.exe" "$tmp.json" "$abi" || status=$?
    rm -f "$tmp.exe" "$tmp.json"
    if [ "$status" = 0 ] || [ "$status" = 3 ]; then printf '%s' "$now" >"$seen"; fi
  done
  for pair in $CCC_UPDATE_SOURCES; do
    abi=${pair%%=*}
    url=${pair#*=}
    now=$(head_of "$url")
    if [ -z "$now" ]; then
      say "$abi: cannot reach $url"
      continue
    fi
    seen="$CCC_UPDATE_STATE/$abi.seen"
    [ -f "$seen" ] && [ "$(cat "$seen")" = "$now" ] && continue
    tmp="$CCC_UPDATE_STATE/$abi.apk"
    if ! curl -fsSL --max-time 1200 -o "$tmp" "$url"; then
      say "$abi: the download failed"
      rm -f "$tmp"
      continue
    fi
    status=0
    sign "$tmp" "$abi" || status=$?
    rm -f "$tmp"
    # a failure is tried again on the next run
    if [ "$status" = 0 ] || [ "$status" = 3 ]; then printf '%s' "$now" >"$seen"; fi
  done
}

case "${1:-}" in
  sign)
    sign "${2:?apk}" "${3:?abi}"
    ;;
  copy)
    copy "${2:?exe}" "${3:?info}" "${4:?arch}"
    ;;
  sync)
    sync
    ;;
  *)
    sed -n '2,8p' "$0"
    exit 2
    ;;
esac
