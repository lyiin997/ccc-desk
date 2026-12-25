#!/usr/bin/env bash
# Writes FILE.json next to a Windows installer: the number of its build
# (flutter/assets/ccc_build.json, written by ccc/brand.sh), its size and its
# SHA-256. The build publishes both; our server publishes the installer for the
# in-app update only when it matches this description (publish.sh).
#
#   describe.sh FILE
set -euo pipefail

file=${1:?file}
cd "$(dirname "$0")/../.."
info=$(tr -d '\r\n' <flutter/assets/ccc_build.json)
case "$info" in
  '{'*'}') ;;
  *)
    echo "describe.sh: no build number in flutter/assets/ccc_build.json" >&2
    exit 1
    ;;
esac
size=$(wc -c <"$file" | tr -d ' ')
sha=$(sha256sum "$file" | cut -d' ' -f1)
printf '%s, "size": %s, "sha256": "%s"}\n' "${info%\}}" "$size" "$sha" >"$file.json"
cat "$file.json"
