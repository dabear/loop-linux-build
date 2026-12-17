# loop-linux-build

Build the [Loop](https://github.com/LoopKit/Loop) iPhone app on **Linux** and run it in Apple's iOS Simulator, without
macOS. These scripts glue together existing open-source projects; they contain no Apple software and download nothing
on your behalf that you have not asked for.

> **Status: work in progress.** **Loop builds on Linux** (LoopKit's `dev` branch, the whole `LoopWorkspace`
> scheme), and that Linux-built app **runs in Apple's Simulator** on a Mac. Verified on Fedora 45 arm64 and on Ubuntu 26.04
> x86-64 in Docker (the primary path). See [What is verified](#what-is-verified).

## Quick start

Everything is scripted and runs without questions. Pick one:

| You have | Run (on the Mac unless noted) | What happens |
|---|---|---|
| **A Linux computer with Docker (recommended)** | `curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh \| bash` (on Linux) | builds Loop in a container: nothing installed on the host, no sudo; the app lands in `~/loop-linux-build/out/Loop.app.tar.gz` |
| A Mac with Xcode | `./run-in-lima.sh` | builds Loop in a Linux VM on the Mac, runs it there |
| A Mac with Xcode, and a Linux server with Docker | `./build-on-server.sh user@server` | builds Loop on the server in Docker, brings the app back, runs it in the Mac's Simulator on a freshly erased iPhone |
| A Linux computer without Docker | `curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh \| NATIVE=1 bash` (on Linux) | installs the tools on the host itself, then builds Loop |
| A Linux-built `Loop.app.tar.gz` | `./run-in-apple-simulator.sh Loop.app.tar.gz` | installs it on a freshly erased iPhone in the Mac's Simulator |

No Linux computer? [Build on a GitHub Actions runner](docs/GITHUB-ACTIONS.md) (read its license caveat first).

Each command downloads what it needs: the simulator tool, the iOS runtime, Swift and Loop's source. The only thing
you provide is Xcode, for its iOS SDK (see [What you need](#what-you-need)).

> **Not for dosing.** A simulator build is for development and testing only. It is not a way to run Loop for real
> diabetes management. This is not medical advice; talk to your care team about any change to your therapy.

## Contents

- [How it works](#how-it-works)
- [What you need](#what-you-need)
- [Option D: on a Linux computer with Docker (recommended)](#option-d-on-a-linux-computer-with-docker-recommended)
- [Option A: on a Mac, in a Linux VM](#option-a-on-a-mac-in-a-linux-vm)
- [Option B: on a Linux server with Docker, run on the Mac](#option-b-on-a-linux-server-with-docker-run-on-the-mac)
- [Option C: on a Linux computer without Docker](#option-c-on-a-linux-computer-without-docker)
- [Run a Linux build in Apple's Simulator](#run-a-linux-build-in-apples-simulator)
- [What each script does](#what-each-script-does)
- [Settings you can change](#settings-you-can-change)
- [What is verified](#what-is-verified)
- [Licenses and Apple's terms](#licenses-and-apples-terms)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Known build risks in Loop](docs/BLOCKERS.md)
- [Is the simulator download safe?](docs/PROVENANCE.md)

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

This repository adds only what was missing to make that work for Loop:

| File | What it is |
|---|---|
| `setup-linux.sh` | Prepares a Linux machine: packages, the simulator tool, the iOS runtime, Swift, the iOS SDK |
| `loop-fixes.sh` | Applies small, listed Linux-compatibility fixes to Loop's cloned source (today: one) |
| `build-loop.sh` | Gets Loop's source, builds it, starts a simulated iPhone, installs and launches Loop, takes a screenshot |
| `get.sh` | On Linux: one-line install; clones or updates this repository, then runs `build-in-docker.sh` (Docker) or `run-on-linux.sh` |
| `build-in-docker.sh` | On Linux with Docker: setup and build in a container, results in `out/` |
| `find-xcode.sh` | Finds Xcode (or copies it from a Mac) and checks CPU, memory and disk, for `build-in-docker.sh` and `run-on-linux.sh` |
| `run-on-linux.sh` | On Linux: finds or fetches Xcode, then runs `setup-linux.sh` and `build-loop.sh`, unattended |
| `build-on-server.sh` | On a Mac: builds on a Linux server in Docker, downloads the app, runs it in the Mac's Simulator |
| `run-in-apple-simulator.sh` | On a Mac: installs a simulator build on a freshly erased iPhone in Apple's Simulator, launches it, takes a screenshot |
| `Dockerfile` | Ubuntu 26.04 image with the packages baked in, used by `build-in-docker.sh` |
| `run-in-lima.sh` | On a Mac: creates a Fedora Linux VM with [Lima](https://lima-vm.io) and runs the two scripts in it |
| `tools/plutil`, `tools/PlistBuddy` | Small Python stand-ins for two macOS tools that Loop's build scripts call |
| `tests/run.sh` | Compares the stand-ins with Apple's real tools (run on a Mac) |

## What you need

| | Minimum |
|---|---|
| Linux | for the native route: Ubuntu 26.04+ or Fedora 41+ (xtool needs libimobiledevice 1.4.0; Ubuntu 24.04 and Debian 13 ship 1.3.0). With Docker any distribution works: the image is Ubuntu 26.04. Kernel 6.11+ recommended |
| CPU | x86-64 or arm64, 8 cores recommended |
| Memory | 16 GB for the machine or VM (8 GB minimum) |
| Disk | about 80 GB free (iOS runtime 8 GB download and 24 GB unpacked, toolchain, Loop's source and build) |
| GPU | optional: without a Vulkan GPU the simulator draws on the CPU, which is slower |
| Xcode | one copy of Xcode, as `Xcode.app` or `Xcode.xip`, to take the iOS SDK from (see below) |
| Network | about 15 GB of downloads the first time |

**Getting the iOS SDK.** The SDK (the headers and libraries an iOS app compiles against) only comes inside Xcode.
Either point the scripts at an installed `Xcode.app` (Option A does this for you), or download `Xcode.xip` with a free
Apple ID from <https://developer.apple.com/download/all/?q=Xcode> in any browser and copy it to the Linux machine.
The iOS simulator runtime itself downloads without an Apple ID.

## Option D: on a Linux computer with Docker (recommended)

The primary path: everything runs in a container, so nothing is installed on the computer and no `sudo` is needed.
You need Docker (your user able to run `docker`), about 60 GB of disk, and Xcode for the iOS SDK.

1. **Make Xcode available**, any one of:
   - put `Xcode.xip` in `~/Downloads` (downloaded with a free Apple ID, see [What you need](#what-you-need));
   - copy `Xcode.app` to `~/xcode/`;
   - or let the script copy it from your Mac: add `XCODE_FROM=you@your-mac` to the command below.
2. **Run it** (one command, no questions):
   ```sh
   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
   ```
   `get.sh` clones this repository into `~/loop-linux-build` and runs `build-in-docker.sh`. That first checks that
   Docker works for your user, the CPU type and the free disk space, and stops with what to do if something is
   missing. Then it builds the image (Ubuntu 26.04 with the packages baked in; a few minutes the first time), runs the
   setup and the Loop build in a container (the first run can take 30 minutes or more), and copies the results to
   `~/loop-linux-build/out/`. Only progress lines are shown; the full log is `out/container.log`.
3. **Use the result:** `out/Loop.app.tar.gz` is a simulator build of Loop. Copy it to a Mac and run
   `./run-in-apple-simulator.sh Loop.app.tar.gz` there ([details](#run-a-linux-build-in-apples-simulator)).
   If the build fails, the script ends with an error and the last lines of the log; `out/build.log` has the build.

If Docker is installed but your user may not use it, the script says so: run `sudo usermod -aG docker $USER`, log out
and in again, and run it again. If Docker is not installed at all, `get.sh` sets up on the computer itself instead
(Option C).

The container runs with `--privileged` because the simulator tool uses user namespaces. That gives it full access to
the computer; only this project's scripts run in it, and only Xcode is mounted into it (read-only).

Running it again updates Loop's source and rebuilds; downloads and the toolchain stay in the Docker volume
`loop-linux-home`, so later runs take minutes. To remove everything: `docker rm -f loop-linux-build; docker volume rm
loop-linux-home; docker rmi loop-linux-build`. If a run fails after updating these scripts, removing the volume
(`docker volume rm loop-linux-home`) starts the setup from scratch.

In CI (for example a GitHub-hosted Linux runner) run `XCODE_SRC=/path/to/Xcode.xip ./build-in-docker.sh`: it needs
no terminal, exits non-zero on failure, and leaves `out/Loop.app.tar.gz` and `out/container.log`. Such runners have
little free disk, so free space first; the script warns when there is less than about 60 GB.

From a Mac, `./build-on-server.sh user@server` does the same on a Linux server and runs the result in the Mac's
Simulator in one go (Option B).

## Option A: on a Mac, in a Linux VM

This keeps Apple's SDK on Apple hardware (see [Apple's terms](#licenses-and-apples-terms)) and needs no Linux
computer.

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
   The first run installs Lima, creates a Fedora VM called `iossim` (8 CPUs, 20 GB memory or less on a Mac with under
   28 GB, 250 GB disk, grows as needed), and runs the setup and the build inside it. It takes a while the first time: roughly 10 minutes of
   downloads, 10 minutes of toolchain setup, then the Loop build.
5. **Look at the result** in `out/`: `build.log`, `loop-running.png` (a screenshot of Loop in the simulator) and
   `app.log`.

To build again later (for example a newer Loop), run `./run-in-lima.sh` again; finished setup steps are skipped.
To build a different branch: `LOOP_REF=main ./run-in-lima.sh`.

To remove everything: `limactl delete --force iossim`.

## Option B: on a Linux server with Docker, run on the Mac

The server builds; the Mac runs the result. The server only needs Docker, SSH access and about 60 GB of disk; the
simulator is not used there.

1. **On the Mac:** install Xcode and get this repository (steps 1 and 3 of Option A).
2. **Run it:**
   ```sh
   ./build-on-server.sh user@server
   ```
   It copies the scripts and your Xcode (about 10 GB, once; later runs copy only changes), builds the Docker image,
   runs the setup and the Loop build in a container with `BUILD_ONLY=1`, downloads `Loop.app.tar.gz` and the logs
   into `out/` (the logs also when the build fails), and runs the app in Apple's Simulator on an erased iPhone called "Loop Linux build".
3. **Look at the result:** the Simulator (DeviceHub in Xcode 27) shows Loop; `out/` has the app, `build.log` and
   `apple-sim-screenshot.png`.

To reuse an SSH connection you already have open (for example one that needed a password), start it with
`ssh -M -S ~/.ssh/server.sock -o ControlPersist=8h user@server` and run
`SSH="ssh -S ~/.ssh/server.sock" ./build-on-server.sh user@server`.

The image has the system packages baked in, and both `docker build` and the container use the host's network (Docker's
bridge network can be very slow behind a VPN; see [Troubleshooting](docs/TROUBLESHOOTING.md#docker)).

The container keeps its downloads (simulator tool, Swift, SDK, Loop's source, build cache) in the Docker volume
`loop-linux-home`, so the second run takes minutes. It runs with `--privileged` because the simulator tool uses user
namespaces; use a server you trust. Note [Apple's terms](#licenses-and-apples-terms): a server that is not a Mac runs
Apple's SDK outside them.

## Option C: on a Linux computer without Docker

One command, run on the Linux computer; it installs the tools on the computer itself:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | NATIVE=1 bash
```

`get.sh` clones this repository into `~/loop-linux-build` (or updates it) and runs `run-on-linux.sh`, which:

1. **Finds Xcode** for the iOS SDK, in this order:
   - `XCODE_SRC`, if you set it;
   - `~/Downloads/Xcode*.xip`, `~/xcode/Xcode*.app`, `~/Xcode*.app`, `/opt/Xcode*.app`;
   - with `XCODE_FROM=user@mac`: copies `/Applications/Xcode*.app` from that Mac over SSH (about 10 GB, once);
   - otherwise it stops and says where to put Xcode. (Run directly in a terminal, after an earlier run has installed
     the simulator tool, `run-on-linux.sh` can instead download Xcode with it; that needs an Apple ID sign-in.)
2. Runs `setup-linux.sh`, then `build-loop.sh`.
3. Leaves the results in `~/loop-build-out/`.

Settings pass through as environment variables, for example:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | NATIVE=1 XCODE_FROM=me@my-mac BUILD_ONLY=1 bash
```

It checks the CPU type, memory and free disk first (about 80 GB). `sudo` may ask for your password (for packages)
unless it is passwordless; without a terminal to type it in, the script stops and says so. On Debian and Ubuntu the setup switches
`/bin/sh` to bash (Loop's build scripts need it), and on Ubuntu 24.04+ it allows unprivileged user namespaces (the
simulator needs them); both without prompts. With `BUILD_ONLY=1` the result is `~/loop-build-out/Loop.app.tar.gz`,
ready for [Apple's Simulator on a Mac](#run-a-linux-build-in-apples-simulator).

## Run a Linux build in Apple's Simulator

On a Mac with Xcode:

```sh
./run-in-apple-simulator.sh out/Loop.app.tar.gz     # or a Loop.app folder
```

It unpacks the app, creates an iPhone 17 Pro called "Loop Linux build" on the newest iOS runtime (or **erases** it if
it exists, so Loop starts on a clean phone), boots it, opens the Simulator window (DeviceHub in Xcode 27), installs
and launches the app, takes a screenshot (`out/apple-sim-screenshot.png`) and prints the app's log. If the install is
refused for the signature, it re-signs the app ad hoc and tries again. `ERASE=0` keeps the phone's data, `DEVICE=` picks
another name. Remove the phone with the `xcrun simctl delete` command it prints.

## What each script does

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
   to build your own changes, push them to a fork and set `LOOP_REPO`.
2. Applies `loop-fixes.sh` to the clone (see [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md#building-loop)).
3. Builds the `LoopWorkspace` scheme for the simulator with `x86sim dev build`. The log goes to `build.log`. The
   app's bundle ID is set to `com.linuxbuild.loopkit.Loop`, since there is no Apple team ID to build it from.
4. Creates a simulated iPhone (`iPhone 17 Pro`) the first time, starts it and waits for its home screen (the first
   boot is slow when the screen is drawn on the CPU).
5. Installs and launches Loop, waits, takes a screenshot and saves Loop's log.

## Settings you can change

Set these as environment variables before a script, for example `LOOP_REF=main ./build-loop.sh`. `build-in-docker.sh`
passes the setup and build settings below into the container when they are set.

| Variable | Default | Used by |
|---|---|---|
| `XCODE_SRC` | searched (run-on-linux, build-in-docker) | setup: `Xcode.app` or `Xcode.xip` to take the SDK from |
| `XCODE_FROM` | (none) | run-on-linux, build-in-docker: `user@mac` to copy Xcode from |
| `NATIVE` | `0` | get.sh: `1` sets up on the computer itself even when Docker is installed |
| `RUNTIME_BUILD` | `24A434` (iOS 27.0) | setup: simulator runtime; match it to your Xcode's iOS version |
| `SIM_VER` | pinned release | setup: simulator tool version |
| `SIM_SHA256` | pinned for the default arm64 release | setup: expected SHA-256 of the simulator tool's AppImage |
| `SIM_DIR` | `~/sim` | setup and build: where the simulator tool is unpacked |
| `SWIFT_VER` | `6.4.3` | setup (arm64): swift.org Swift version |
| `LOOP_REPO` | LoopKit's LoopWorkspace | build: git URL (use your fork to build your own changes) |
| `LOOP_REF` | `dev` | build: branch or tag |
| `SCHEME` | `LoopWorkspace` | build: Xcode scheme |
| `BUILD_SETTINGS` | deployment targets, bundle ID | build: `KEY=VALUE` build settings (replaces the defaults) |
| `PHONE`, `MODEL` | `loop`, `iPhone 17 Pro` | build: simulated device |
| `OUT` | `~/loop-build-out` | build: where logs and the screenshot go |
| `BUILD_ONLY` | `0` (`1` in build-in-docker) | setup and build: `1` skips the iOS runtime and the simulator run, and only builds |
| `VM`, `VM_MEMORY` | `iossim`, `20` (less on a smaller Mac) | run-in-lima: VM name, memory in GB for a new VM |
| `SSH` | `ssh` | build-on-server: ssh command (for example with `-S socket`) |
| `XCODE_APP` | first `/Applications/Xcode*.app` | run-in-lima, build-on-server: the Xcode to use |
| `NO_SIM` | `0` | build-on-server: `1` stops after downloading the app |
| `DEVICE`, `ERASE` | `Loop Linux build`, `1` | run-in-apple-simulator: phone name, erase it first |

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
