# CCC remote desktop client

This branch builds **CCC**, a rebranded build of [RustDesk](https://github.com/rustdesk/rustdesk)
1.5.5 for use with a self-hosted server. RustDesk is free software under the
[AGPL-3.0](../LICENCE); so is this build, and this repository is its complete source.

What differs from upstream:

- `ccc/brand.sh` — applied by the build right after checkout. It sets the app name to CCC,
  swaps the icons for the ones in `ccc/assets/`, gives the Android app its own application id,
  and bakes in the self-hosted ID/relay server, its public key and the account (API) server.
- `.github/workflows/` — trimmed to the two packages that are published: the Windows x64
  installer and the Android arm64 apk. `ccc-build.yml` runs on every push to this branch
  and uploads both to the `ccc-1.5.5` release.

Everything else is upstream RustDesk, unmodified. The app's own "About" page keeps the upstream
copyright and licence information.

To point the build at another server, change the variables at the top of `ccc/brand.sh`.
