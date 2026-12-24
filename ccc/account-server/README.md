# CCC account server

The server behind `rd.cccwms.com`: [rustdesk-api](https://github.com/lejianwen/rustdesk-api)
v2.7 with the CCC additions in `ccc.patch`:

- registration and password reset with an e-mail verification code;
- every signed-in device is bound to its account, and the account's devices are listed;
- one-time tickets that let devices of the same account connect without a password.

`build.sh <work-dir>` fetches the upstream sources, applies the patch and builds `apimain`.
The end-to-end test (`ccc/e2e`) builds and runs it this way.
