#!/usr/bin/env bash
# Builds the CCC account server: rustdesk-api (https://github.com/lejianwen/rustdesk-api)
# at a fixed commit, plus ccc.patch (e-mail registration, the devices of an account,
# password-less access between them).
#
#   build.sh <work-dir>      leaves the sources and the "apimain" binary in <work-dir>
#
# Needs git, Go and a C compiler (sqlite). To cross-compile set GOOS/GOARCH/CC first.
# ccc.patch is "git diff <COMMIT> HEAD" of the working copy the server is developed in.
set -euo pipefail

UPSTREAM=https://github.com/lejianwen/rustdesk-api.git
COMMIT=222792419f8b55c17b36bf5f423ec5ed7a53e2c4

here=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: build.sh <work-dir>}
mkdir -p "$out"
cd "$out"
git init -q .
git -c core.autocrlf=false fetch -q --depth 1 "$UPSTREAM" "$COMMIT"
git -c core.autocrlf=false checkout -q FETCH_HEAD
git apply --whitespace=nowarn "$here/ccc.patch"
# upstream does not keep go.sum complete; the versions are pinned by go.mod
CGO_ENABLED=1 GOFLAGS=-mod=mod go build -trimpath -o apimain ./cmd
echo "built $out/apimain"
