#!/usr/bin/env bash
# Publishes the Android apk for the in-app update (flutter/lib/models/ccc_update.dart).
#
#   publish.sh sign APK ABI    sign APK with our key and publish it as the latest for ABI
#   publish.sh sync            fetch the apks the build published; `sign` those that changed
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
#   CCC_UPDATE_SOURCES       for `sync`: "ABI=URL ABI=URL ..."
set -euo pipefail

home=$(cd "$(dirname "$0")" && pwd)
if [ -f "$home/env" ]; then
  # shellcheck disable=SC1091
  . "$home/env"
fi
: "${CCC_UPDATE_WWW:?}" "${CCC_UPDATE_KEYSTORE:?}" "${CCC_UPDATE_KEYPASS_FILE:?}"
: "${CCC_UPDATE_APKSIGNER:=apksigner}"
: "${CCC_UPDATE_SOURCES:=}"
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

sync() {
  local pair abi url seen now tmp status
  mkdir -p "$CCC_UPDATE_STATE"
  exec 9>"$CCC_UPDATE_STATE/lock"
  flock -n 9 || { say "another run is at work"; return 0; }
  for pair in $CCC_UPDATE_SOURCES; do
    abi=${pair%%=*}
    url=${pair#*=}
    # what the last answer after the redirects says about the file
    # (while the build replaces the file, it is not there for a moment)
    now=$({ curl -fsSIL --max-time 60 "$url" 2>/dev/null || true; } | tr -d '\r' |
      awk 'tolower($1)=="last-modified:"{m=$0} tolower($1)=="content-length:"{l=$0} END{if (m != "") print m " " l}')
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
  sync)
    sync
    ;;
  *)
    sed -n '2,6p' "$0"
    exit 2
    ;;
esac
