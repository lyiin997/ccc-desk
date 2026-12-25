# In-app update

Both the Android app and the installed Windows client update themselves from
our own server. Android first; Windows is at the end.

## Android

The Android app updates itself: it asks our server which build is the latest,
downloads the apk, checks its SHA-256 and opens the system installer on it.

| Part | Where |
| --- | --- |
| The number of a build, written into the apk | `ccc/brand.sh` → `flutter/assets/ccc_build.json` |
| The app: check, download, ask, install | `flutter/lib/models/ccc_update.dart`, `flutter/lib/mobile/widgets/ccc_update_banner.dart`, `CccUpdate.kt` |
| The server: sign and publish | `publish.sh` in this folder |
| Test on an emulator | `ccc/e2e/update.sh` |

## Why the server signs

Android installs an update only when it is signed like the app it replaces.
The build on GitHub signs with a throw-away key, a new one every time. So the
server fetches every apk the build publishes and signs it again with one key
that never leaves the server. Whoever installs the apk from the server once is
updated from then on; an apk taken from the GitHub release is not.

## What the server publishes

`publish.sh` writes into the folder that the account server serves as
`/upload/ccc-app/android/`:

- `<abi>.json`: `{"build", "version", "time", "commit", "file", "size", "sha256"}`
- `CCC-<build>-<abi>.apk`: the signed apk (the latest two are kept)
- `CCC-<abi>.apk`: the latest one under a name that does not change, for the
  first install by hand

The app asks for `<api server>/upload/ccc-app/android/<abi>.json` a few seconds
after it starts, when it comes back to the front after an hour, and every six
hours. Off mobile data it downloads right away; on mobile data it asks first.

## On the server

Everything is in `/opt/rustdesk-server/app-update`, owned by the user of the
account server:

- `publish.sh`: this script
- `env`: the settings (see the top of the script)
- `ccc-android.p12`, `ccc-android.pass`: the key and its password, readable by
  that user only. **Lose them and every phone has to uninstall and install
  again.**
- `jre/`, `apksigner.jar`: a Java runtime of its own (nothing else on the
  server uses it) and the signer of the Android build tools

`ccc-app-update.timer` runs `publish.sh sync` every three minutes; it only
downloads when the file of the release changed. `journalctl -u ccc-app-update`
shows what it did.

`index.html` of this folder is the download page for the first install:
it is served as `/upload/ccc-app/`.

## Windows

The installed client updates itself without a question: its service
(`src/ccc_update.rs`) asks the server 90 seconds after it starts and then every
30 minutes. When the server has a newer build and nobody is connected, it
downloads the installer, checks size and SHA-256 and runs it with `--update`,
the way the stock auto update does. A client that is not installed (run from
its folder) does not update.

The server it asks is fixed when the client is built (`SERVER` in
`src/ccc_update.rs`) and is not a setting, because the service runs what it
downloads with the rights of the system.

The installer needs no signing. The build publishes, next to it, a description
(`describe.sh` → `CCC-...exe.json`: build number, size, SHA-256), and
`publish.sh` publishes the installer into `/upload/ccc-app/windows/` only when
it matches that description:

- `x86_64.json`: like the one for Android
- `CCC-<build>-x86_64.exe`, and `CCC-x86_64.exe` for the latest
