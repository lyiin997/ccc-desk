# End-to-end tests

Run by `.github/workflows/ccc-e2e.yml` on every push to `ccc`, on Android
emulators with the apk of the `ccc-1.5.5` release and a sandbox of the servers
(official ID/relay server, the account server of `ccc/account-server`) on the
runner itself. Nothing here talks to the real servers, except one refused login
that `phones.sh` sends on purpose.

| Script | What must work |
| --- | --- |
| `phones.sh` | Two phones sign in to one account. One allows remote control; the other opens it from "My devices" and gets in without a password. |
| `update.sh` | A phone with one build finds the next build on the server, downloads it and installs it through the system installer, from inside the app. The next build is signed by `ccc/app-update/publish.sh`, the script of the real server. |
| `monitors.sh` | A phone opens a computer with two monitors (official RustDesk for Linux on Xorg with the dummy driver, one monitor red, one green). Both monitors show side by side at once; one finger moves the pointer onto either; the options switch to one monitor and back. |

Helpers: `ui.py` drives a phone through adb (taps by label, real one-finger
drags, screenshots with the accessibility tree), `colors.py` tells from a
screenshot which monitor is shown, `sandbox-api.sh` prepares the account server.

The screenshots and logs of the last run are published as `e2e-results.zip` in
the `ccc-e2e` release.

Words in the commit message that change a run:

- `[any apk]`: do not wait for an apk built from this commit (for work on the
  tests themselves).
- `[monitors only]`: skip `phones.sh`.
- `[update only]`: skip `phones.sh` and `monitors.sh`.

Things learned the hard way:

- The session page gives `uiautomator` no tree; its toolbar is tapped by
  position. Dialogs on top of it do have a tree.
- `adb shell input swipe` reaches the session page as two pointers, which it
  takes for a two-finger gesture. `ui.py drag` writes real touch events.
- The ID server treats what comes from 127.0.0.1 as an admin command, so the
  phones use the runner's own address, not 10.0.2.2.
- Xvfb cannot split its screen into RandR monitors; Xorg with the dummy driver
  can (`xrandr --setmonitor`).
