#!/usr/bin/env bash
# A throw-away account server for tests: its own folder, its own database, one account.
#
#   sandbox-api.sh prepare <apimain> <account-server-sources> <dir>
#       lays out <dir> so that "cd <dir> && ./apimain" starts the server on port 21114
#   sandbox-api.sh seed <dir> [url]
#       once the server answers: creates the test account and writes its login to
#       <dir>/account.env (EMAIL=, PASSWORD=); nothing secret is printed
set -euo pipefail

cmd=${1:-}
case "$cmd" in
prepare)
  bin=$2 src=$3 dir=$4
  mkdir -p "$dir/data" "$dir/runtime"
  cp "$bin" "$dir/"
  cp -r "$src/conf" "$src/resources" "$dir/"
  # The clients of the test reach it over plain HTTP on this machine.
  sed -i -e 's/^lang: .*/lang: "en"/' -e 's/^  api-addr: .*/  api-addr: "127.0.0.1:21114"/' "$dir/conf/config.yaml"
  printf '\nccc:\n  email-register: true\n  account-access: true\n' >>"$dir/conf/config.yaml"
  ;;
seed)
  dir=$2 url=${3:-http://127.0.0.1:21114}
  exe=$(cd "$dir" && ls apimain* | head -1)
  for _ in $(seq 1 60); do
    curl -fs -m 3 "$url/api/ccc/options" >/dev/null && break
    sleep 1
  done
  curl -fs -m 5 "$url/api/ccc/options" >/dev/null || { echo "account server does not answer at $url" >&2; exit 1; }
  rnd() { head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c "$1"; }
  admin_pw=$(rnd 20) email="e2e@ccc.test" pw="E2e$(rnd 14)"
  (cd "$dir" && "./$exe" reset-admin-pwd "$admin_pw" >/dev/null 2>&1)
  token=$(curl -fs -m 10 -X POST "$url/api/admin/login" -H 'Content-Type: application/json' \
    -d "{\"username\":\"admin\",\"password\":\"$admin_pw\",\"platform\":\"e2e\"}" |
    grep -o '"token":"[^"]*"' | head -1 | cut -d'"' -f4)
  [ -n "$token" ] || { echo "admin login failed" >&2; exit 1; }
  res=$(curl -s -m 10 -X POST "$url/api/admin/user/create" -H 'Content-Type: application/json' \
    -H "api-token: $token" \
    -d "{\"username\":\"$email\",\"email\":\"$email\",\"group_id\":1,\"status\":1}")
  echo "create account: $res"
  (cd "$dir" && "./$exe" reset-pwd 2 "$pw" >/dev/null 2>&1)
  printf 'EMAIL=%s\nPASSWORD=%s\n' "$email" "$pw" >"$dir/account.env"
  code=$(curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST "$url/api/login" -H 'Content-Type: application/json' \
    -d "{\"username\":\"$email\",\"password\":\"$pw\",\"id\":\"100000001\",\"uuid\":\"seed\",\"type\":\"account\",\"deviceInfo\":{\"os\":\"linux\",\"type\":\"client\",\"name\":\"seed\"}}")
  echo "test account login: HTTP $code"
  [ "$code" = 200 ]
  ;;
*)
  sed -n '2,9p' "$0"
  exit 2
  ;;
esac
