#!/usr/bin/env bash
# End-to-end test of the monitor strip: a phone opens a computer that has two
# monitors and must show both side by side in one picture. Showing one monitor
# at a time must keep working, and the pointer must reach both monitors.
#
# The computer is the official RustDesk for Linux, run on this machine on an X
# server with two monitors: the left one all red, the right one all green.
#
# Expects: emulator A booted with the apk installed, the sandbox ID server
# running on this machine (see ../../.github/workflows/ccc-e2e.yml), and in the
# environment
#   KEY        public key of the sandbox ID server
#   ID_HOST    address of the sandbox ID server
#   E2E_OUT    folder for screenshots and logs
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
A=${A:-emulator-5554}
PKG=com.cccwms.remote
PEER_VERSION=${PEER_VERSION:-1.4.2}
: "${KEY:?}" "${ID_HOST:?}" "${E2E_OUT:?}"
mkdir -p "$E2E_OUT"
export DISPLAY=:77
tmp=${RUNNER_TEMP:-/tmp}

ui() { python3 "$here/ui.py" "$@"; }
note() { echo "$(date +%H:%M:%S) $*" | tee -a "$E2E_OUT/steps.log"; }
problems=()
problem() {
  note "PROBLEM: $*"
  problems+=("$*")
}

finish() {
  ui "$A" shot monitors-end
  adb -s "$A" logcat -d >"$E2E_OUT/logcat-monitors.txt" 2>/dev/null
  import -window root "$E2E_OUT/computer-end.png" 2>/dev/null
  mkdir -p "$E2E_OUT/computer-logs"
  cp -r "$HOME"/.local/share/logs/RustDesk/* "$E2E_OUT/computer-logs/" 2>/dev/null
}
fail() {
  note "FAILED: $*"
  echo "::error title=CCC monitors::$*"
  finish
  exit 1
}

# What the phone shows now: "both", "red", "green" or "other".
showing() {
  local name=$1 png out
  ui "$A" shot "$name" >/dev/null
  png=$(ls -t "$E2E_OUT"/*-"$name".png 2>/dev/null | head -1)
  [ -n "$png" ] || { echo other; return; }
  out=$(python3 "$here/colors.py" "$png")
  echo "$(date +%H:%M:%S) $name: $out" >>"$E2E_OUT/steps.log"
  for want in both red green; do
    if python3 "$here/colors.py" "$png" "$want" >/dev/null; then
      echo "$want"
      return
    fi
  done
  echo other
}
# Waits until the phone shows $1; $2 names the screenshots.
expect() {
  local want=$1 name=$2 i got=other
  for i in $(seq 1 12); do
    sleep 3
    got=$(showing "$name-$i")
    [ "$got" = "$want" ] && { note "the phone shows: $got"; return 0; }
  done
  note "the phone shows: $got (wanted $want)"
  return 1
}
pointer_x() { xdotool getmouselocation 2>/dev/null | sed -E 's/^x:([0-9]+).*/\1/'; }

note "computer: an X server with two monitors"
sudo apt-get update -qq >/dev/null 2>&1
sudo apt-get install -y -qq xserver-xorg-core xserver-xorg-video-dummy x11-xserver-utils x11-utils imagemagick xdotool python3-pil >"$E2E_OUT/apt.log" 2>&1 ||
  fail "could not install the X tools"
# Xvfb cannot split its screen into monitors; Xorg with the dummy driver can.
cat >"$tmp/xorg.conf" <<'XORG'
Section "ServerFlags"
  Option "AutoAddDevices" "false"
  Option "AutoEnableDevices" "false"
  Option "DontVTSwitch" "true"
EndSection
Section "Device"
  Identifier "dummy"
  Driver "dummy"
  VideoRam 256000
EndSection
Section "Monitor"
  Identifier "monitor"
  HorizSync 5.0-1000.0
  VertRefresh 5.0-200.0
  Modeline "1600x600" 80.00 1600 1664 1824 2048 600 603 613 650
EndSection
Section "Screen"
  Identifier "screen"
  Device "dummy"
  Monitor "monitor"
  DefaultDepth 24
  SubSection "Display"
    Depth 24
    Virtual 1600 600
    Modes "1600x600"
  EndSubSection
EndSection
XORG
sudo sh -c "nohup Xorg :77 -ac -noreset -nolisten tcp -config '$tmp/xorg.conf' -logfile '$tmp/xorg.log' >'$tmp/xorg.out' 2>&1 &"
for i in $(seq 1 30); do xdpyinfo >/dev/null 2>&1 && break; sleep 1; done
sudo cat "$tmp/xorg.log" >"$E2E_OUT/xorg.log" 2>/dev/null
xdpyinfo >/dev/null 2>&1 || fail "the X server did not start (xorg.log)"
monitors() { xrandr --listmonitors 2>/dev/null | grep -c '^ *[0-9]*:'; }
out=$(xrandr 2>/dev/null | awk '/ connected/ {print $1; exit}')
{
  xrandr
  echo "--- split ${out:-?} into two monitors"
  xrandr --setmonitor ccc-left 800/212x600/159+0+0 "${out:-DUMMY0}"
  xrandr --setmonitor ccc-right 800/212x600/159+800+0 none
  xrandr --listmonitors
  if [ "$(monitors)" != 2 ]; then
    echo "--- two outputs instead"
    xrandr --delmonitor ccc-left
    xrandr --delmonitor ccc-right
    xrandr --output DUMMY0 --mode 800x600 --pos 0x0
    xrandr --addmode DUMMY1 800x600
    xrandr --output DUMMY1 --mode 800x600 --pos 800x0
    xrandr
    xrandr --listmonitors
  fi
} >"$E2E_OUT/xrandr.log" 2>&1
[ "$(monitors)" = 2 ] || fail "the X server does not have two monitors (xrandr.log)"
convert -size 1600x600 "xc:#ff0000" -fill "#00ff00" -draw "rectangle 800,0 1599,599" "$tmp/desktop.png"
timeout 30 display -window root "$tmp/desktop.png" >>"$E2E_OUT/xrandr.log" 2>&1
import -window root "$E2E_OUT/computer-start.png"
python3 "$here/colors.py" "$E2E_OUT/computer-start.png" both >>"$E2E_OUT/steps.log" ||
  fail "the two monitors of the computer are not red and green"

note "computer: RustDesk $PEER_VERSION for Linux"
curl -fsSL -o "$tmp/rustdesk.deb" \
  "https://github.com/rustdesk/rustdesk/releases/download/$PEER_VERSION/rustdesk-$PEER_VERSION-x86_64.deb" ||
  fail "could not download RustDesk for Linux"
sudo apt-get install -y -qq "$tmp/rustdesk.deb" >>"$E2E_OUT/apt.log" 2>&1 || fail "could not install RustDesk for Linux"
# the package starts a system service; this test runs the program as this user instead
sudo systemctl disable --now rustdesk >/dev/null 2>&1
sudo pkill -x rustdesk >/dev/null 2>&1
sleep 2
cfg="$HOME/.config/rustdesk"
mkdir -p "$cfg"
pw="e2e${RANDOM}x${RANDOM}"
printf "password = '%s'\n" "$pw" >"$cfg/RustDesk.toml"
printf "[options]\ncustom-rendezvous-server = '%s'\nrelay-server = '%s'\nkey = '%s'\n" "$ID_HOST" "$ID_HOST" "$KEY" >"$cfg/RustDesk2.toml"
XDG_SESSION_TYPE=x11 RUSTDESK_FORCED_DISPLAY_SERVER=x11 LIBGL_ALWAYS_SOFTWARE=1 \
  nohup dbus-run-session -- rustdesk --server >"$E2E_OUT/computer.log" 2>&1 &
id=
for i in $(seq 1 30); do
  sleep 2
  id=$(timeout 10 rustdesk --get-id 2>/dev/null | tr -dc '0-9')
  [ "${#id}" -ge 6 ] && break
done
[ "${#id}" -ge 6 ] || fail "the computer has no ID"
note "computer: ID $id"
sleep 10

note "phone: point it at the sandbox"
dir=/data/data/$PKG/app_flutter
adb -s "$A" root >/dev/null
sleep 3
adb -s "$A" wait-for-device
adb -s "$A" shell settings put global window_animation_scale 0
adb -s "$A" shell settings put global transition_animation_scale 0
adb -s "$A" shell settings put global animator_duration_scale 0
if ! adb -s "$A" shell "test -s $dir/CCC2.toml"; then
  adb -s "$A" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 20
fi
adb -s "$A" shell am force-stop "$PKG"
sleep 2
printf "[options]\ncustom-rendezvous-server = '%s'\nrelay-server = '%s'\napi-server = 'http://10.0.2.2:21114'\nkey = '%s'\n" "$ID_HOST" "$ID_HOST" "$KEY" >"$tmp/CCC2.toml"
adb -s "$A" push "$tmp/CCC2.toml" /data/local/tmp/CCC2.toml >/dev/null
adb -s "$A" shell "cp /data/local/tmp/CCC2.toml $dir/CCC2.toml && chown \$(stat -c %u:%g $dir) $dir/CCC2.toml && chmod 600 $dir/CCC2.toml && restorecon $dir/CCC2.toml"
adb -s "$A" shell "test -s $dir/CCC2.toml" || fail "could not write the sandbox settings on the phone"
adb -s "$A" logcat -c

note "phone: open the computer"
adb -s "$A" shell "am start -a android.intent.action.VIEW -d 'rustdesk://connect/$id?password=$pw' $PKG" >/dev/null
first=other
for i in $(seq 1 20); do
  sleep 3
  first=$(showing "open-$i")
  [ "$first" != other ] && break
done
[ "$first" != other ] || fail "the phone does not show the computer"
note "the phone shows at first: $first"
import -window root "$E2E_OUT/computer-connected.png" 2>/dev/null

# 1. both monitors side by side, without touching anything
expect both strip || problem "the phone does not show both monitors side by side"

# 2. the pointer reaches both monitors: in mouse mode a swipe moves it
xdotool mousemove 100 300
note "pointer of the computer, placed by this script: $(xdotool getmouselocation 2>&1)"
x0=$(pointer_x)
for i in 1 2 3 4 5 6; do adb -s "$A" shell input swipe 200 700 900 700 600; sleep 1; done
x1=$(pointer_x)
ui "$A" shot pointer-right >/dev/null
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do adb -s "$A" shell input swipe 900 700 200 700 600; sleep 1; done
x2=$(pointer_x)
ui "$A" shot pointer-left >/dev/null
note "pointer of the computer: x=$x0, after swipes to the right x=$x1, after swipes to the left x=$x2"
if [ -n "$x1" ] && [ -n "$x2" ] && [ "$x1" -ge 800 ] && [ "$x2" -lt 800 ]; then
  note "the pointer was moved onto the right monitor and back onto the left one"
else
  problem "the pointer did not reach both monitors (x=$x0 -> $x1 -> $x2)"
fi

# 3. one monitor at a time, and back to all of them
# The session page gives uiautomator no tree, so its buttons are tapped by
# position, as fractions of the screen: the toolbar's second button opens the
# options, and the monitor buttons are the first row in them.
size=$(adb -s "$A" shell wm size | tr -d '\r' | sed -E 's/.*: *//' | tail -1)
sw=${size%x*}
sh=${size#*x}
at() { adb -s "$A" shell input tap $((sw * $1 / 1000)) $((sh * $2 / 1000)); }
note "screen of the phone: ${sw}x${sh}; tree of the session page: $(adb -s "$A" shell uiautomator dump /sdcard/ccc-probe.xml 2>&1 | tr -d '\r' | tail -1)"
# name, x and y in thousandths of the screen
pick() {
  at 174 967
  sleep 3
  ui "$A" shot "options-$1" >/dev/null
  [ -n "${2:-}" ] || return 1
  at "$2" "$3"
  sleep 2
}
if pick second "${OPT_2:-}" "${OPT_Y:-}"; then
  expect green second || problem "monitor 2 alone is not shown"
else
  problem "where the monitor buttons are is not known yet (see the options screenshot)"
  adb -s "$A" shell input tap $((sw / 2)) $((sh / 50)) # tap outside to close the options
  sleep 2
fi
if pick first "${OPT_1:-}" "${OPT_Y:-}"; then
  expect red first || problem "monitor 1 alone is not shown"
else
  adb -s "$A" shell input tap $((sw / 2)) $((sh / 50))
  sleep 2
fi
if pick all "${OPT_ALL:-}" "${OPT_Y:-}"; then
  expect both again || problem "back on all monitors, they are not both shown"
else
  adb -s "$A" shell input tap $((sw / 2)) $((sh / 50))
  sleep 2
fi

finish
if [ "${#problems[@]}" -gt 0 ]; then
  for p in "${problems[@]}"; do echo "::error title=CCC monitors::$p"; done
  note "FAILED: ${#problems[@]} problem(s): ${problems[*]}"
  exit 1
fi
note "PASSED: the phone shows both monitors of the computer in one picture"
echo "::notice title=CCC monitors::passed: both monitors in one picture, the pointer reaches both, one at a time works"
