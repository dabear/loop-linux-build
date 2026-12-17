# Get Xcode from Apple (one-off)

The iOS SDK only comes inside Xcode. You can download `Xcode.xip` (the compressed installer, a *xip* file) in any
browser with a free Apple ID and copy it to the Linux computer. Or let `get-xcode.sh` do it.

**On GitHub Actions you need none of this.** The workflow **1 · Get Xcode (one time)** takes, by default, the Xcode
that GitHub has installed on its macOS runner (Xcode 27.0, build `27A266a`), checks its build and Apple's signature,
and keeps it in your repository's cache. No Apple ID. See [GITHUB-ACTIONS.md](GITHUB-ACTIONS.md). Apple's terms
below still apply: the build uses the SDK on Linux.

An `Xcode.app` works as well as `Xcode.xip` everywhere (`XCODE_SRC=/path/to/Xcode.app`, or in `~/xcode/`).

`get-xcode.sh` downloads `Xcode.xip` from Apple with your Apple ID, using the simulator tool's own Apple sign-in
(x86Sim), and puts it in `~/xcode`, where the build scripts look. You run it yourself, once; the build never signs in
to Apple. When the file is already there, it does nothing.

> **Apple's terms. Read this first.** Downloading Xcode means accepting Apple's
> [Xcode and Apple SDKs Agreement](https://www.apple.com/legal/sla/docs/xcode.pdf). It allows Xcode and Apple's SDKs
> only on **Apple-branded computers**. On a Linux PC, a server or a GitHub runner that is not a Mac, downloading and
> using them is outside those terms. This project does not decide this for you. The script stops unless you set
> `ACCEPT_APPLE_TERMS=1` yourself.

On the Linux computer, in this repository's folder (`~/loop-linux-build` after `get.sh`):

```sh
APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh            # here, on Linux
APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh --docker   # or in this project's Docker container
```

In a terminal it asks for the password, and for a two-factor code if Apple wants one (the code shows on your iPhone,
iPad or Mac). Then it downloads Xcode (several GB; run it again to resume an interrupted download) and prints where
the file is. Then run the build as usual.

**Without a terminal** (a script, an SSH command), give everything up front:

- the password in `APPLE_ID_PASSWORD`, or better in a file only you can read: `APPLE_ID_PASSWORD_FILE=~/apple-pw`
  (`chmod 600` it). The script hands it to x86Sim in a temporary 0600 file and deletes that at the end; the password
  is never on a command line or in the output. (An environment variable can be read by other processes of your own
  user, and by root, while the script starts; the file avoids that.)
- a **verification code** in `APPLE_2FA_CODE`, made just before you run it, if Apple would ask for one:
  - iPhone or iPad: **Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code**
  - Mac: **System Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code**

  A code works once and for a few minutes. After a sign-in with a code, Apple trusts the computer for a while, and
  later sign-ins there need only the password.

Other settings: `XCODE_VERSION` (default `27.0`, which matches the default iOS runtime; if Apple lists a release
without the `.0`, use `27`), `XCODE_DIR` (default `~/xcode`).

**Apple ID.** A free Apple ID is enough; no paid developer membership. A new Apple ID may first need to accept the
Apple Developer Agreement once at <https://developer.apple.com/account>. If you prefer, make a separate Apple ID just
for this.

**What is kept, and how to delete it.**

| What | Where | Delete with |
|---|---|---|
| `Xcode_<version>.xip` | `~/xcode` (or `XCODE_DIR`) | `rm ~/xcode/Xcode_*.xip` |
| Apple sign-in session (Apple ends it after about a day) | the Secret Service keyring if there is one, else the 0600 file `~/.config/x86sim/apple-account.session`; beside it `apple-account.json` (status) and `apple-terms.json` (when you accepted the terms) | `~/sim/squashfs-root/AppRun account logout`; or remove the files: `rm ~/.config/x86sim/apple-account.* ~/.config/x86sim/apple-terms.json` (with a keyring also `secret-tool clear service x86sim-apple-account`) |
| With `--docker` | only the `.xip` is kept: the container, with its session, is removed at the end | |

The password itself is never kept.

**`--docker`** runs the same script in this project's Docker image, as your user, with only `~/xcode` mounted
writable for that run. The password goes in as a mounted 0600 file, not as a container variable (those show in
`docker inspect`). Use it when the computer is not set up for the native route, or when the simulator tool does not
start there.
