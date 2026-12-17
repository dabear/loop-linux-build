# loop-linux-build

This builds the [Loop](https://github.com/LoopKit/Loop) iPhone app on a **Linux** computer, without a Mac. You get a
*simulator build* of Loop: a copy of the app that runs in Apple's iPhone simulator on a Mac. It is for testing and
development.

> **Not for dosing.** A simulator build is not a way to run Loop for real diabetes management. Do not use it to dose
> insulin. This is not medical advice. Talk to your care team about any change to your therapy.

> **Work in progress.** It works on the setups we tested. See [What is verified](#what-is-verified).

A signed `Loop.ipa` for a real iPhone is an advanced, opt-in option: [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone).

## Contents

- [What you need](#what-you-need)
- [Build Loop](#build-loop)
- [If something goes wrong](#if-something-goes-wrong)
- [Advanced](#advanced)
  - [Other ways to build](#other-ways-to-build)
    - [Option A: on a Mac, in a Linux VM](#option-a-on-a-mac-in-a-linux-vm)
    - [Option B: on a Linux server with Docker, run on the Mac](#option-b-on-a-linux-server-with-docker-run-on-the-mac)
    - [Option C: on a Linux computer without Docker](#option-c-on-a-linux-computer-without-docker)
    - [Option E: with GitHub Actions](#option-e-with-github-actions)
  - [The Docker build in detail](#the-docker-build-in-detail)
  - [Run a Linux build in Apple's Simulator](#run-a-linux-build-in-apples-simulator)
  - [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone)
  - [Get Xcode from Apple (one-off)](#get-xcode-from-apple-one-off)
  - [Settings you can change](#settings-you-can-change)
  - [What each script does](#what-each-script-does)
  - [How it works](#how-it-works)
  - [What is verified](#what-is-verified)
  - [Files in this repository](#files-in-this-repository)
  - [Licenses and Apple's terms](#licenses-and-apples-terms)
  - [More documents](#more-documents)

## What you need

- A **Linux computer with Docker**. Docker runs programs in a sealed box (a *container*), so the build changes
  nothing else on your computer.
- About **60 GB** of free disk space.
- **Xcode**, Apple's developer tool, for its iOS **SDK** (the files an iPhone app is built against). One copy is
  enough, as `Xcode.app` or as the download file `Xcode.xip`.
- A **Mac**, to see the app. It runs in Apple's **Simulator**, a program that comes with Xcode and shows a virtual
  iPhone.

**How to get Xcode:** either you already have it, or you download it once from Apple with your Apple ID by running
`get-xcode.sh`. Read Apple's terms first: [Get Xcode from Apple](#get-xcode-from-apple-one-off).

## Build Loop

1. On the Linux computer, put Xcode where the build looks: `Xcode.xip` in `~/Downloads`, or `Xcode.app` in `~/xcode/`.
2. Run this one command. It asks no questions:
   ```sh
   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
   ```
3. Wait. The first time takes about 35 minutes (measured: 34 on a 4-core server, of which 13 build the Docker image
   from Ubuntu's pinned package snapshot). Later runs reuse all that and take a few minutes.
4. Find the result in `~/loop-linux-build/out/Loop.app.tar.gz`. That is Loop, built for the simulator.
5. On a Mac with Xcode, get this repository (`git clone https://github.com/dabear/loop-linux-build.git`) and copy
   `Loop.app.tar.gz` into it.
6. On the Mac, run `./run-in-apple-simulator.sh Loop.app.tar.gz`. It sets up a fresh virtual iPhone in Apple's
   Simulator, installs Loop and opens it. The phone is **erased** each time, so Loop starts clean.

Two optional settings: `LOOP_WORKSPACE` is the Git address of the Loop source, and `LOOP_BRANCH` is the branch to
build (default `dev`). For example, to build the `main` branch:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | LOOP_BRANCH=main bash
```

The old names `LOOP_REPO` and `LOOP_REF` still work. All settings: [Settings you can change](#settings-you-can-change).

## If something goes wrong

- **It says Xcode was not found:** it stops before any big download and prints your choices. See step 1 above.
- **"your user may not use Docker":** run `sudo usermod -aG docker $USER`, log out and in again, and run it again.
  Note that this lets your user control the whole computer through Docker; on a shared computer ask its admin.
- **"Docker is not running":** start it, for example `sudo systemctl start docker`.
- **Downloads crawl:** Docker's network can be very slow behind a VPN. Try without the VPN.
- **A run fails after the scripts were updated:** run `docker volume rm loop-linux-home` and run it again. The setup
  then starts from scratch.

The logs are `~/loop-linux-build/out/container.log` and `out/build.log`. More cases and fixes:
[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

---

# Advanced

Everything below is for people who want another way to build, more settings, or the details.

## Other ways to build

| You have | Run | What happens |
|---|---|---|
| A Mac with Xcode | `./run-in-lima.sh` | builds Loop in a Linux VM on the Mac, runs it there ([Option A](#option-a-on-a-mac-in-a-linux-vm)) |
| A Mac with Xcode, and a Linux server with Docker | `./build-on-server.sh user@server` | builds Loop on the server in Docker, brings the app back, runs it in the Mac's Simulator on a freshly erased iPhone ([Option B](#option-b-on-a-linux-server-with-docker-run-on-the-mac)) |
| A Linux computer without Docker | `curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh \| NATIVE=1 bash` | installs the tools on the host itself, then builds Loop ([Option C](#option-c-on-a-linux-computer-without-docker)) |
| A Linux-built `Loop.app.tar.gz` | `./run-in-apple-simulator.sh Loop.app.tar.gz` | installs it on a freshly erased iPhone in the Mac's Simulator |
| No Linux computer | GitHub Actions | [Option E](#option-e-with-github-actions) |

The Linux computer with Docker, from [Build Loop](#build-loop), is Option D: [details](#the-docker-build-in-detail).

### Option A: on a Mac, in a Linux VM

A *VM* (virtual machine) is a computer simulated inside your computer. This keeps Apple's SDK on Apple hardware
(see [Apple's terms](#licenses-and-apples-terms)) and needs no Linux computer.

1. **Install Xcode** from the App Store or developer.apple.com, if it is not already there. Open it once.
2. **Install Homebrew** if you do not have it: <https://brew.sh>.
3. **Get this repository:**
   ```sh
   git clone https://github.com/dabear/loop-linux-build.git
   cd loop-linux-build
   ```
4. **Run it** (one command, no questions):
   ```sh
   ./run-in-lima.sh
   ```
   The first run installs [Lima](https://lima-vm.io), creates a Fedora VM called `iossim` (8 CPUs, 20 GB memory or
   less on a Mac with under 28 GB, 250 GB disk, grows as needed), and runs the setup and the build inside it. It
   takes a while the first time: roughly 10 minutes of downloads, 10 minutes of toolchain setup, then the Loop build.
5. **Look at the result** in `out/`: `build.log`, `loop-running.png` (a screenshot of Loop in the simulator) and
   `app.log`.

To build again later (for example a newer Loop), run `./run-in-lima.sh` again; finished setup steps are skipped.
To build a different branch: `LOOP_BRANCH=main ./run-in-lima.sh`.

To remove everything: `limactl delete --force iossim`.

### Option B: on a Linux server with Docker, run on the Mac

The server builds; the Mac runs the result. The server only needs Docker, SSH access and about 60 GB of disk; the
simulator is not used there.

1. **On the Mac:** install Xcode and get this repository (steps 1 and 3 of Option A).
2. **Run it:**
   ```sh
   ./build-on-server.sh user@server
   ```
   It copies the scripts and your Xcode (about 10 GB, once; later runs copy only changes), builds the Docker image,
   runs the setup and the Loop build in a container with `BUILD_ONLY=1`, downloads `Loop.app.tar.gz` and the logs
   into `out/` (the logs also when the build fails), and runs the app in Apple's Simulator on an erased iPhone called
   "Loop Linux build".
3. **Look at the result:** the Simulator (DeviceHub in Xcode 27) shows Loop; `out/` has the app, `build.log` and
   `apple-sim-screenshot.png`.

With no Xcode on the Mac, it uses an `Xcode*.xip` in the server's `~/xcode` instead (downloaded there once with
`./get-xcode.sh --docker`, see [Get Xcode from Apple](#get-xcode-from-apple-one-off)), and then only downloads the
app, since Apple's Simulator needs Xcode on the Mac. If neither exists, it stops and prints that command.

To reuse an SSH connection you already have open (for example one that needed a password), start it with
`ssh -M -S ~/.ssh/server.sock -o ControlPersist=8h user@server` and run
`SSH="ssh -S ~/.ssh/server.sock" ./build-on-server.sh user@server`.

The image has the system packages baked in, and both `docker build` and the container use the host's network (Docker's
bridge network can be very slow behind a VPN; see [Troubleshooting](docs/TROUBLESHOOTING.md#docker)).

The container keeps its downloads (simulator tool, Swift, SDK, Loop's source, build cache) in the Docker volume
`loop-linux-home`, so the second run takes minutes. It runs with `--privileged` because the simulator tool uses user
namespaces; use a server you trust. Note [Apple's terms](#licenses-and-apples-terms): a server that is not a Mac runs
Apple's SDK outside them.

### Option C: on a Linux computer without Docker

One command, run on the Linux computer. It installs the tools on the computer itself:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | NATIVE=1 bash
```

`get.sh` clones this repository into `~/loop-linux-build` (or updates it) and runs `run-on-linux.sh`, which:

1. **Finds Xcode** for the iOS SDK, in this order:
   - `XCODE_SRC`, if you set it;
   - `~/Downloads/Xcode*.xip`, `~/xcode/Xcode*.xip`, `~/xcode/Xcode*.app`, `~/Xcode*.app`, `/opt/Xcode*.app`;
   - with `XCODE_FROM=user@mac`: copies `/Applications/Xcode*.app` from that Mac over SSH (about 10 GB, once);
   - otherwise it stops before any download and says what to do, including the one-off
     `APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh`
     ([Get Xcode from Apple](#get-xcode-from-apple-one-off)). It never signs in to Apple by itself.
2. Runs `setup-linux.sh`, then `build-loop.sh`.
3. Leaves the results in `~/loop-build-out/`.

Settings pass through as environment variables, for example:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | NATIVE=1 XCODE_FROM=me@my-mac BUILD_ONLY=1 bash
```

**What this changes on the computer.** It checks the CPU type, memory and free disk first (about 80 GB). `sudo` may
ask for your password (for packages) unless it is passwordless; without a terminal to type it in, the script stops and
says so. On Debian and Ubuntu the setup switches `/bin/sh` to bash (Loop's build scripts need it), and on Ubuntu 24.04+
it allows unprivileged user namespaces (the simulator needs them); both without prompts. With `BUILD_ONLY=1` the
result is `~/loop-build-out/Loop.app.tar.gz`, ready for
[Apple's Simulator on a Mac](#run-a-linux-build-in-apples-simulator). The Docker route changes none of this.

### Option E: with GitHub Actions

A GitHub-hosted Linux machine builds Loop and gives you `Loop.app.tar.gz` as a download. It runs the same
`build-in-docker.sh`. Read the license caveat first: [docs/GITHUB-ACTIONS.md](docs/GITHUB-ACTIONS.md). Using Apple's
SDK on GitHub's Linux machines is outside Apple's terms (see [Apple's terms](#licenses-and-apples-terms)).

## The Docker build in detail

This is Option D, the primary path from [Build Loop](#build-loop). Everything runs in a container, so nothing is
installed on the computer and no `sudo` is needed. Your user must be able to run `docker`.

Xcode can come from any one of these:

- `Xcode.xip` in `~/Downloads` (downloaded with a free Apple ID from
  <https://developer.apple.com/download/all/?q=Xcode> in any browser);
- `Xcode.app` copied to `~/xcode/`;
- a copy from your Mac: add `XCODE_FROM=you@your-mac` to the command;
- a one-off download from Apple:
  `APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh --docker`
  ([Get Xcode from Apple](#get-xcode-from-apple-one-off); read Apple's terms there first).

Without Xcode the script stops before any download and prints these choices.

What `get.sh` does: it clones this repository into `~/loop-linux-build` and runs `build-in-docker.sh`. That first
checks that Docker works for your user, the CPU type and the free disk space, and stops with what to do if something
is missing. Then it builds the image (Ubuntu 26.04 with the packages baked in; a few minutes the first time), runs the
setup and the Loop build in a container (the first run can take 30 minutes or more), and copies the results to
`~/loop-linux-build/out/`. Only progress lines are shown; the full log is `out/container.log`. If the build fails, the
script ends with an error and the last lines of the log; `out/build.log` has the build.

If Docker is installed but your user may not use it, the script says so: run `sudo usermod -aG docker $USER`, log out
and in again, and run it again. If Docker is not installed at all, `get.sh` sets up on the computer itself instead
([Option C](#option-c-on-a-linux-computer-without-docker)).

**`--privileged`.** The container runs with `--privileged` because the simulator tool uses user namespaces. That gives
it full access to the computer. Only this project's scripts run in it, and only Xcode is mounted into it (read-only).

**Running it again** updates Loop's source and rebuilds. Downloads and the toolchain stay in the Docker volume
`loop-linux-home`, so later runs take minutes. To remove everything:
`docker rm -f loop-linux-build; docker volume rm loop-linux-home; docker rmi loop-linux-build`. If a run fails after
updating these scripts, removing the volume (`docker volume rm loop-linux-home`) starts the setup from scratch.

**In CI** (for example a GitHub-hosted Linux runner) run `XCODE_SRC=/path/to/Xcode.xip ./build-in-docker.sh`: it needs
no terminal, exits non-zero on failure, and leaves `out/Loop.app.tar.gz` and `out/container.log`. Such runners have
little free disk, so free space first; the script warns when there is less than about 60 GB.

From a Mac, `./build-on-server.sh user@server` does the same on a Linux server and runs the result in the Mac's
Simulator in one go ([Option B](#option-b-on-a-linux-server-with-docker-run-on-the-mac)).

**Other hardware needs** (these are for the native route; the Docker image is Ubuntu 26.04, so with Docker any Linux
distribution works):

| | Minimum |
|---|---|
| Linux | native route: Ubuntu 26.04+ or Fedora 41+ (xtool needs libimobiledevice 1.4.0; Ubuntu 24.04 and Debian 13 ship 1.3.0). Kernel 6.11+ recommended |
| CPU | x86-64 or arm64, 8 cores recommended |
| Memory | 16 GB for the machine or VM (8 GB minimum) |
| Disk | about 80 GB free native (iOS runtime 8 GB download and 24 GB unpacked, toolchain, Loop's source and build); about 60 GB with Docker |
| GPU | optional: without a Vulkan GPU the simulator draws on the CPU, which is slower |
| Xcode | one copy, as `Xcode.app` or `Xcode.xip`, to take the iOS SDK from |
| Network | about 15 GB of downloads the first time |

## Run a Linux build in Apple's Simulator

On a Mac with Xcode:

```sh
./run-in-apple-simulator.sh out/Loop.app.tar.gz     # or a Loop.app folder
```

It unpacks the app, creates an iPhone 17 Pro called "Loop Linux build" on the newest iOS runtime (or **erases** it if
it exists, so Loop starts on a clean phone), boots it, opens the Simulator window (DeviceHub in Xcode 27), installs
and launches the app, takes a screenshot (`out/apple-sim-screenshot.png`) and prints the app's log. If the install is
refused for the signature, it re-signs the app ad hoc and tries again. `ERASE=0` keeps the phone's data, `DEVICE=`
picks another name. Remove the phone with the `xcrun simctl delete` command it prints.

## Signed builds for a real iPhone

With `BUILD_TARGET=device` the build makes a Release build of Loop for real iPhones and signs it with your own
certificate and provisioning profiles, like LoopKit's own CI build: the result is `out/Loop.ipa`. Simulator builds stay
the default and are not changed by any of this.

> **Read this first.** Loop is an automated insulin dosing app. A device build made here uses a toolchain that neither
> Apple nor LoopKit has validated: swift.org's Swift compiler with x86Sim's changes, and Linux stand-ins for Xcode's
> tools (Swift Build behind x86Sim's `xcodebuild`, asset and storyboard compilers, `rcodesign` for signing). A wrong
> build can dose wrongly. Test it thoroughly, for example with a simulated pump and CGM, before you rely on it. This is
> not medical advice. Talk to your care team about any change to your therapy.
>
> Apple's terms: signing an app outside Xcode on a computer that is not a Mac is outside the Xcode and Apple SDKs
> Agreement, as for the SDK itself (see [Apple's terms](#licenses-and-apples-terms)).

The build stops unless you set `DEVICE_BUILD_ACK=1`, and prints the warning above at the start and at the end.

**What you need.**

- An Apple Developer Program membership and its **team ID** (10 characters, Apple Developer > Membership).
- A signing **certificate with its private key** as a `.p12` file, and its password (Apple Development, or Apple
  Distribution for Ad Hoc and App Store profiles).
- One **provisioning profile** per bundle ID, each listing that certificate. With `MAIN` = `com.<TEAM_ID>.loopkit`
  (or your `MAIN_APP_BUNDLE_IDENTIFIER`):

  | Target | Bundle ID | Capabilities its profile needs |
  |---|---|---|
  | Loop | `MAIN` | App Groups (`group.MAINGroup`), HealthKit, Push Notifications, SiriKit, NFC Tag Reading, Time Sensitive Notifications |
  | Loop Intent Extension | `MAIN.Loop-Intent-Extension` | App Groups |
  | Loop Widget Extension | `MAIN.LoopWidgetExtension` | App Groups |
  | Loop Status Extension (`main` branch) | `MAIN.statuswidget` | App Groups |
  | WatchApp | `MAIN.LoopWatch` | none |
  | WatchApp Extension (`main` branch) | `MAIN.LoopWatch.watchkitextension` | HealthKit, SiriKit |

  Use **Development** or **Ad Hoc** profiles that list your iPhone's UDID to install the `.ipa` directly; an **App
  Store** profile only works through TestFlight (this project does not upload anything). You can register the IDs and
  capabilities in Apple Developer (Certificates, Identifiers & Profiles), or with LoopWorkspace's own GitHub workflows
  "Add Identifiers" and "Create Certificates", then download the profiles there.

**Put them in a folder outside this repository** (the build refuses one inside it, since this folder goes to Docker
and to build servers), readable only by you:

```sh
umask 077 && mkdir -p ~/loop-signing/profiles
cp ~/Downloads/Certificates.p12 ~/loop-signing/cert.p12
cp ~/Downloads/*.mobileprovision ~/loop-signing/profiles/       # file names do not matter
# in bash; typed, so the password stays out of the shell's history:
read -rs -p "p12 password: " pw && printf '%s\n' "$pw" > ~/loop-signing/cert.password && unset pw
chmod 600 ~/loop-signing/cert.p12 ~/loop-signing/cert.password
```

**Build** (Docker, as in [Build Loop](#build-loop); the setup is the same):

```sh
BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR=~/loop-signing TEAM_ID=ABCDE12345 ./build-in-docker.sh
```

The same variables work with `./run-on-linux.sh` (without Docker) and `./build-on-server.sh user@server` (from a Mac);
for GitHub Actions see [docs/GITHUB-ACTIONS.md](docs/GITHUB-ACTIONS.md#signed-builds-for-a-real-iphone).
`out/` then has `Loop.ipa`, `build.log` and `revision.txt`. Install the `.ipa` with Apple Configurator or Xcode's
Devices window on a Mac, or a tool such as `ideviceinstaller` on Linux.

**What happens.**

1. Before anything is downloaded: the opt-in, the warning, and the inputs (files present, `cert.p12` and
   `cert.password` mode 0600, at least one profile, `TEAM_ID` well-formed).
2. A Release build for `generic/platform=iOS` with signing turned off, through x86Sim's `xcodebuild` (`x86sim dev build`
   has no device mode for Xcode workspaces), with `MAIN_APP_BUNDLE_IDENTIFIER`, `DEVELOPMENT_TEAM` and
   `LOOP_DEVELOPMENT_TEAM` from your inputs.
3. `sign-loop.sh` matches every bundle in the app (the app, its extensions, the watch app and its extension) to the
   profile for its bundle ID (an exact ID before a wildcard), and checks, **before anything is signed**, that the
   profile is for `TEAM_ID`, lists the certificate in `cert.p12`, has not expired, and allows **every entitlement**
   that target's entitlements file in Loop's source asks for (`Loop/Loop.entitlements` and the extensions' files). A
   failure names the target, the entitlement and the profile, for example:
   ```
   error: Loop (com.ABCDE12345.loopkit): entitlement com.apple.developer.healthkit (requested by Loop/Loop.entitlements) is not in profile "Loop Dev" (loop.mobileprovision); enable that capability for com.ABCDE12345.loopkit in Apple Developer and download the profile again
   ```
4. It signs inside-out with `rcodesign` (installed by x86Sim's setup): frameworks, then each extension and the watch
   app with its own profile embedded and its own entitlements, then the app. It packs `Loop.ipa`.
5. It unpacks the `.ipa` and, for every bundle, prints and checks the signature read back from the executable
   (identifier, team, the certificate from `cert.p12`, the entitlements) and the embedded profile, checks that every
   framework is signed, and runs `rcodesign verify`. If anything is off, no `.ipa` is kept.

**How the secrets are handled.** The certificate and its password are files, never command-line arguments (rcodesign
gets `--p12-password-file`, openssl `-passin file:`), never printed, and never a Docker container variable (which
`docker inspect` would show): Docker mounts `SIGNING_DIR` read-only at `/run/signing`, and the container copies it into
a private temporary folder if its user may not read the files. `build-on-server.sh` copies the folder to the server's
`~/.loop-linux-signing` (0700) for the run and deletes it afterwards, also after a failure. `.gitignore` and
`.dockerignore` exclude `*.p12`, `*.mobileprovision`, `cert.password` and `*.ipa`. `TEAM_ID` and the bundle ID are not
secret: they are in every signed app.

| Variable | Default | |
|---|---|---|
| `BUILD_TARGET` | `simulator` | `device` for a signed `Loop.ipa` |
| `DEVICE_BUILD_ACK` | (none) | must be `1` for a device build |
| `SIGNING_DIR` | (none) | the folder above |
| `TEAM_ID` | (none) | your Apple team ID |
| `MAIN_APP_BUNDLE_IDENTIFIER` | `com.$TEAM_ID.loopkit` | Loop's main bundle ID, as in `LoopConfigOverride.xcconfig` |

**App Store Connect API key: not supported.** x86Sim can provision automatically with an API key (`ASC_KEY_ID`,
`ASC_ISSUER_ID`), but only for xtool projects, and it does not enable HealthKit, SiriKit, NFC or time-sensitive
notifications, or assign an app group to several bundle IDs, all of which Loop needs. Make the profiles once in Apple
Developer or with LoopWorkspace's workflows instead. Details: [docs/SIGNING-DESIGN.md](docs/SIGNING-DESIGN.md).

**What is tested.** `tests/signing-flow.sh` (on a Mac, with a throwaway self-signed certificate, synthetic profiles,
Loop's real entitlements files and stand-ins for x86sim, rcodesign, docker, ssh and rsync) covers the opt-in, the
input checks, profile matching, the entitlement checks, the signing order, the checks after signing, the Docker, server
and GitHub Actions plumbing, and that the password never shows up in output or arguments. **Not yet tested**: a real
Release device build of Loop with x86Sim, real `rcodesign` signing, Apple-issued profiles, installing on an iPhone, and
the Docker and GitHub Actions runs themselves. Treat the first `.ipa` you make with extra care.

## Get Xcode from Apple (one-off)

The iOS SDK only comes inside Xcode. You can download `Xcode.xip` (the compressed installer, a *xip* file) in any
browser with a free Apple ID and copy it to the Linux computer. Or let `get-xcode.sh` do it.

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
  is never on a command line or in the output.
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

## Settings you can change

Set these as environment variables before a script, for example `LOOP_BRANCH=main ./build-loop.sh`. `build-in-docker.sh`
passes the setup and build settings below into the container when they are set.

| Variable | Default | Used by |
|---|---|---|
| `XCODE_SRC` | searched (run-on-linux, build-in-docker) | setup: `Xcode.app` or `Xcode.xip` to take the SDK from |
| `XCODE_FROM` | (none) | run-on-linux, build-in-docker: `user@mac` to copy Xcode from |
| `APPLE_ID`, `APPLE_ID_PASSWORD` or `APPLE_ID_PASSWORD_FILE`, `APPLE_2FA_CODE`, `ACCEPT_APPLE_TERMS` | (none) | get-xcode: see [Get Xcode from Apple](#get-xcode-from-apple-one-off) |
| `XCODE_VERSION`, `XCODE_DIR` | `27.0`, `~/xcode` | get-xcode: Xcode version to download, and where to |
| `NATIVE` | `0` | get.sh: `1` sets up on the computer itself even when Docker is installed |
| `RUNTIME_BUILD` | `24A434` (iOS 27.0) | setup: simulator runtime; match it to your Xcode's iOS version |
| `SIM_VER` | pinned release | setup: simulator tool version |
| `SIM_SHA256` | pinned for the default arm64 release | setup: expected SHA-256 of the simulator tool's AppImage |
| `SIM_DIR` | `~/sim` | setup and build: where the simulator tool is unpacked |
| `LOOP_WORKSPACE` | LoopKit's LoopWorkspace | build: git URL (use your fork to build your own changes) |
| `LOOP_BRANCH` | `dev` | build: branch or tag |
| `LOOP_COMMIT` | (latest of the branch) | build: an exact LoopWorkspace commit, for a reproducible rebuild |
| `SWIFT_VER`, `SWIFT_SHA256` | `6.4.3`, pinned | setup: Swift from swift.org and its checksum ([pinned versions](docs/VERSIONS.md)) |
| `APT_SNAPSHOT` | `20261217T120000Z` | Docker image build argument: Ubuntu's package snapshot |
| `SCHEME` | `LoopWorkspace` | build: Xcode scheme |
| `BUILD_SETTINGS` | deployment targets, bundle ID | build: `KEY=VALUE` build settings (replaces the defaults) |
| `PHONE`, `MODEL` | `loop`, `iPhone 17 Pro` | build: simulated device |
| `OUT` | `~/loop-build-out` | build: where logs and the screenshot go |
| `BUILD_ONLY` | `0` (`1` in build-in-docker) | setup and build: `1` skips the iOS runtime and the simulator run, and only builds |
| `BUILD_TARGET`, `DEVICE_BUILD_ACK`, `SIGNING_DIR`, `TEAM_ID`, `MAIN_APP_BUNDLE_IDENTIFIER` | `simulator`, (none) | build, build-in-docker, build-on-server, run-on-linux: a signed device build, see [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone) |
| `VM`, `VM_MEMORY` | `iossim`, `20` (less on a smaller Mac) | run-in-lima: VM name, memory in GB for a new VM |
| `SSH` | `ssh` | build-on-server: ssh command (for example with `-S socket`) |
| `XCODE_APP` | first `/Applications/Xcode*.app` | run-in-lima, build-on-server: the Xcode to use |
| `NO_SIM` | `0` | build-on-server: `1` stops after downloading the app |
| `DEVICE`, `ERASE` | `Loop Linux build`, `1` | run-in-apple-simulator: phone name, erase it first |

## What each script does

The short list is in [Files in this repository](#files-in-this-repository). The two big ones in detail:

### `setup-linux.sh`

Safe to run again: it skips what is already done.

1. Makes `/bin/sh` bash if it is not (Debian/Ubuntu: `dash` is switched off through debconf, no prompt).
   On Ubuntu 24.04+ it also allows unprivileged user namespaces, with a file in `/etc/sysctl.d/`.
2. Installs system packages with `dnf` or `apt-get`: OpenSSL 3, Vulkan (with Mesa's CPU renderer), compilers, and the
   libraries swift.org's Swift and the simulator tool need. `apt` is told to use IPv4, since on some networks IPv6 to
   Ubuntu's archive is many times slower.
3. Downloads the simulator tool's AppImage from its GitHub release, **checks its SHA-256** against the release's
   `SHA256SUMS` (and, for the default arm64 release, against a hash pinned in the script), and unpacks it to `~/sim`.
4. Installs `tools/plutil` to `~/.local/bin` and `tools/PlistBuddy` to `/usr/libexec/PlistBuddy`, where Loop's build
   scripts call them.
5. Downloads the iOS simulator runtime (default iOS 27.0, build `24A434`) from Apple's public catalogue.
6. On arm64: installs swift.org's **aarch64** Swift (otherwise the simulator tool would fetch the x86-64 one).
7. Runs the simulator tool's own setup: xtool (built from source), rcodesign, ipsw, pymobiledevice3, then extracts the
   iOS SDK from your Xcode and registers it with Swift.
8. Prints a health check.

### `build-loop.sh`

1. Clones [LoopKit/LoopWorkspace](https://github.com/LoopKit/LoopWorkspace) with its submodules into
   `~/src/LoopWorkspace`, or updates it. Updating replaces files changed there (by the last run's fixes and build);
   to build your own changes, push them to a fork and set `LOOP_WORKSPACE`.
2. Applies `loop-fixes.sh` to the clone (see [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md#building-loop)).
3. Builds the `LoopWorkspace` scheme for the simulator with `x86sim dev build`. The log goes to `build.log`. The
   app's bundle ID is set to `com.linuxbuild.loopkit.Loop`, since there is no Apple team ID to build it from.
4. Creates a simulated iPhone (`iPhone 17 Pro`) the first time, starts it and waits for its home screen (the first
   boot is slow when the screen is drawn on the CPU).
5. Installs and launches Loop, waits, takes a screenshot and saves Loop's log.

With `BUILD_TARGET=device`, steps 3 to 5 are replaced by a Release build for real iPhones and `sign-loop.sh`, which
signs it into `Loop.ipa` ([Signed builds for a real iPhone](#signed-builds-for-a-real-iphone)).

## How it works

Apple only ships the iOS Simulator for Macs. The open-source project [x86Sim](https://github.com/x86sim/x86sim)
runs Apple's own, unmodified simulator runtimes on Linux, on top of [Darling](https://github.com/darlinghq/darling)
(which runs macOS's userland on Linux) and draws the screen through Vulkan. It also brings a build toolchain:
swift.org's Swift, Apple's open-source [Swift Build](https://github.com/swiftlang/swift-build) behind a stand-in
`xcodebuild`, and Linux replacements for Xcode's asset, storyboard and App Intents compilers.

On an **arm64** Linux machine (for example a Linux VM on an Apple silicon Mac) the scripts use
[Arm64Sim](https://github.com/arm64sim/arm64sim), a fork of x86Sim for arm64 hosts. On **x86-64** they use x86Sim.

```
Loop source (LoopKit/LoopWorkspace)
        │  x86sim dev build   (Swift + Swift Build + Linux stand-ins for Xcode tools)
        ▼
Loop.app built for the simulator
        │  x86sim install / launch
        ▼
Apple's iOS simulator runtime, running on Linux (Darling + Vulkan or CPU rendering)
```

This repository adds only what was missing to make that work for Loop (see the next section).

## What is verified

| Step | Fedora 45 arm64 (Lima VM on Apple silicon) | Ubuntu 26.04 x86-64 (Docker) | Debian 13 |
|---|---|---|---|
| System packages | yes | yes | too old: libimobiledevice 1.3.0 |
| Simulator tool download and checksum | yes | yes | |
| iOS 27.0 runtime | yes | not used | |
| Swift, xtool, pymobiledevice3, Swift Build | yes | yes | |
| iOS SDK from Xcode.app | yes | yes | |
| Loop builds (LoopKit `dev`, full scheme) | yes: first build about 2.5 min on 8 cores | yes: about 5 min on a 4-core i3 | |
| Loop launches in the simulator on Linux | not yet: the phone's first boot stays dark (arm64 fork, CPU rendering in a VM) | not used | |
| The Linux-built app runs in **Apple's Simulator** on a Mac (iOS 27.0) | yes: "Welcome to Loop" | yes: "Welcome to Loop" (built on the server, run on an erased iPhone with `build-on-server.sh`) | |

The `plutil` and `PlistBuddy` stand-ins match Apple's tools on 124 test cases (`tests/run.sh`, run on a Mac).

Signed device builds are tested only with stand-ins so far (`tests/signing-flow.sh`, 45 checks, on a Mac); a real device
build and signing are not yet verified ([details](#signed-builds-for-a-real-iphone)).

## Files in this repository

| File | What it is |
|---|---|
| `get.sh` | On Linux: one-line install; clones or updates this repository, then runs `build-in-docker.sh` (Docker) or `run-on-linux.sh` |
| `build-in-docker.sh` | On Linux with Docker: setup and build in a container, results in `out/` |
| `Dockerfile` | Ubuntu 26.04 image with the packages baked in, used by `build-in-docker.sh` |
| `find-xcode.sh` | Finds Xcode (or copies it from a Mac) and checks CPU, memory and disk, for `build-in-docker.sh` and `run-on-linux.sh` |
| `get-xcode.sh` | One-off, run by you: downloads `Xcode.xip` from Apple with your Apple ID into `~/xcode` (natively or `--docker`) |
| `fetch-sim.sh` | Downloads, checks and unpacks the simulator tool; used by `setup-linux.sh` and `get-xcode.sh` |
| `run-on-linux.sh` | On Linux: finds Xcode, then runs `setup-linux.sh` and `build-loop.sh`, unattended |
| `setup-linux.sh` | Prepares a Linux machine: packages, the simulator tool, the iOS runtime, Swift, the iOS SDK |
| `loop-fixes.sh` | Applies small, listed Linux-compatibility fixes to Loop's cloned source (today: one) |
| `build-loop.sh` | Gets Loop's source, builds it, starts a simulated iPhone, installs and launches Loop, takes a screenshot |
| `build-on-server.sh` | On a Mac: builds on a Linux server in Docker, downloads the app, runs it in the Mac's Simulator |
| `device-build.sh` | Device builds: the opt-in, the warning and the signing input checks, for the build scripts |
| `sign-loop.sh` | Signs a device build of Loop with your certificate and profiles into `Loop.ipa`, with checks before and after |
| `tools/loop-signing.py` | Profile matching, entitlement checks and signature read-back for `sign-loop.sh` |
| `run-in-apple-simulator.sh` | On a Mac: installs a simulator build on a freshly erased iPhone in Apple's Simulator, launches it, takes a screenshot |
| `run-in-lima.sh` | On a Mac: creates a Fedora Linux VM with [Lima](https://lima-vm.io) and runs the two scripts in it |
| `tools/plutil`, `tools/PlistBuddy` | Small Python stand-ins for two macOS tools that Loop's build scripts call |
| `tests/run.sh` | Compares the stand-ins with Apple's real tools (run on a Mac) |
| `tests/get-xcode-flow.sh` | Tests `get-xcode.sh` and the "no Xcode" stops with stand-ins (no Apple sign-in, no network) |
| `tests/signing-flow.sh` | Tests device builds and signing with a throwaway certificate and stand-ins (on a Mac; no Apple credentials) |
| `docs/` | Troubleshooting, GitHub Actions, build risks, download safety (see below) |

## Licenses and Apple's terms

- **This repository's own files** are scripts and documentation. There is no license file yet; until one is added,
  ask before reusing them.
- **x86Sim and Arm64Sim** are GPL-3.0-or-later. Darling is GPL-3.0. They are downloaded from their own releases, not
  included here.
- **Apple's software** (the iOS SDK inside Xcode and the simulator runtimes) is never included in or redistributed by
  this repository; the scripts download it from Apple or take it from your own Xcode. Apple's Xcode and SDK license
  allows use on **Apple-branded computers**. Running the SDK on non-Apple hardware is outside those terms; a Linux VM
  on a Mac (Option A) stays on Apple hardware. Read Apple's license yourself and decide; x86Sim's README says the
  same.
- **Loop** is MIT-licensed (LoopKit). Its source is cloned from LoopKit, not included here.

## More documents

- [docs/VERSIONS.md](docs/VERSIONS.md): every pinned version and checksum, and how to update them

- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Build Loop with GitHub Actions](docs/GITHUB-ACTIONS.md)
- [Known build risks in Loop](docs/BLOCKERS.md)
- [Signed device builds: research and design](docs/SIGNING-DESIGN.md)
- [Is the simulator download safe?](docs/PROVENANCE.md)
