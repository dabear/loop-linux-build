# loop-linux-build

Build the [Loop](https://github.com/LoopKit/Loop) iPhone app on **Linux** and run it in Apple's iOS Simulator, without
macOS. These scripts glue together existing open-source projects; they contain no Apple software and download nothing
on your behalf that you have not asked for.

> **Status: work in progress.** On Fedora 45 arm64 the setup works and **Loop builds for the iOS simulator**
> (LoopKit's `dev` branch, the whole `LoopWorkspace` scheme). Running it in the simulator is being tested now; this
> page is updated as steps are verified. See [What is verified](#what-is-verified).

> **Not for dosing.** A simulator build is for development and testing only. It is not a way to run Loop for real
> diabetes management. This is not medical advice; talk to your care team about any change to your therapy.

## Contents

- [How it works](#how-it-works)
- [What you need](#what-you-need)
- [Option A: on a Mac, in a Linux VM (easiest)](#option-a-on-a-mac-in-a-linux-vm-easiest)
- [Option B: on a Linux computer](#option-b-on-a-linux-computer)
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
| `run-on-linux.sh` | On a Linux computer: runs the two scripts below in one go, unattended |
| `run-in-lima.sh` | On a Mac: creates a Fedora Linux VM with [Lima](https://lima-vm.io) and runs the two scripts in it |
| `tools/plutil`, `tools/PlistBuddy` | Small Python stand-ins for two macOS tools that Loop's build scripts call |
| `tests/run.sh` | Compares the stand-ins with Apple's real tools (run on a Mac) |

## What you need

| | Minimum |
|---|---|
| Linux | glibc 2.39 or newer and kernel 6.11+ recommended: Fedora 41+, Debian 13, Ubuntu 24.04+ (older kernels run, slower) |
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

## Option A: on a Mac, in a Linux VM (easiest)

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
   The first run installs Lima, creates a Fedora VM called `iossim` (8 CPUs, 20 GB memory, 250 GB disk, grows as
   needed), and runs the setup and the build inside it. It takes a while the first time: roughly 10 minutes of
   downloads, 10 minutes of toolchain setup, then the Loop build.
5. **Look at the result** in `out/`: `build.log`, `loop-running.png` (a screenshot of Loop in the simulator) and
   `app.log`.

To build again later (for example a newer Loop), run `./run-in-lima.sh` again; finished setup steps are skipped.
To build a different branch: `LOOP_REF=main ./run-in-lima.sh`.

To remove everything: `limactl delete --force iossim`.

## Option B: on a Linux computer

1. **Get this repository:**
   ```sh
   git clone https://github.com/dabear/loop-linux-build.git
   cd loop-linux-build
   ```
2. **Make Xcode available:** copy `/Applications/Xcode.app` from a Mac, or download `Xcode.xip` (see
   [What you need](#what-you-need)).
3. **Run it** (one command, no questions; `sudo` asks for your password once unless it is passwordless):
   ```sh
   XCODE_SRC=~/Downloads/Xcode_27.xip ./run-on-linux.sh
   ```
4. **Look at the result** in `~/loop-build-out/`.

On Debian and Ubuntu the setup switches `/bin/sh` to bash (Loop's build scripts need it), and on Ubuntu 24.04+ it
allows unprivileged user namespaces (the simulator needs them). Both are done without prompts; see
[What each script does](#what-each-script-does).

## What each script does

### `setup-linux.sh`

Safe to run again: it skips what is already done.

1. Makes `/bin/sh` bash if it is not (Debian/Ubuntu: `dash` is switched off through debconf, no prompt).
   On Ubuntu 24.04+ it also allows unprivileged user namespaces, with a file in `/etc/sysctl.d/`.
2. Installs system packages with `dnf` or `apt-get`: OpenSSL 3, Vulkan (with Mesa's CPU renderer), compilers, and the
   libraries swift.org's Swift and the simulator tool need.
3. Downloads the simulator tool's AppImage from its GitHub release, **checks its SHA-256** against the release's
   `SHA256SUMS`, and unpacks it to `~/sim`.
4. Installs `tools/plutil` to `~/.local/bin` and `tools/PlistBuddy` to `/usr/libexec/PlistBuddy`, where Loop's build
   scripts call them.
5. Downloads the iOS simulator runtime (default iOS 27.0, build `24A434`) from Apple's public catalogue.
6. On arm64: installs swift.org's **aarch64** Swift (otherwise the simulator tool would fetch the x86-64 one).
7. Runs the simulator tool's own setup: xtool (built from source), rcodesign, ipsw, pymobiledevice3, then extracts the
   iOS SDK from your Xcode and registers it with Swift.
8. Prints a health check.

### `build-loop.sh`

1. Clones [LoopKit/LoopWorkspace](https://github.com/LoopKit/LoopWorkspace) with its submodules into
   `~/src/LoopWorkspace`, or updates it.
2. Applies `loop-fixes.sh` to the clone (see [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md#building-loop)).
3. Builds the `LoopWorkspace` scheme for the simulator with `x86sim dev build`. The log goes to `build.log`. The
   app's bundle ID is set to `com.linuxbuild.loopkit.Loop`, since there is no Apple team ID to build it from.
4. Creates a simulated iPhone (`iPhone 17 Pro`) the first time, starts it and waits for its home screen (the first
   boot is slow when the screen is drawn on the CPU).
5. Installs and launches Loop, waits, takes a screenshot and saves Loop's log.

## Settings you can change

Set these as environment variables before a script, for example `LOOP_REF=main ./build-loop.sh`.

| Variable | Default | Used by |
|---|---|---|
| `XCODE_SRC` | (required) | setup: `Xcode.app` or `Xcode.xip` to take the SDK from |
| `RUNTIME_BUILD` | `24A434` (iOS 27.0) | setup: simulator runtime; match it to your Xcode's iOS version |
| `SIM_VER` | pinned release | setup: simulator tool version |
| `SWIFT_VER` | `6.4.3` | setup (arm64): swift.org Swift version |
| `LOOP_REPO` | LoopKit's LoopWorkspace | build: git URL (use your fork to build your own changes) |
| `LOOP_REF` | `dev` | build: branch or tag |
| `SCHEME` | `LoopWorkspace` | build: Xcode scheme |
| `BUILD_SETTINGS` | deployment targets, bundle ID | build: `KEY=VALUE` build settings (replaces the defaults) |
| `PHONE`, `MODEL` | `loop`, `iPhone 17 Pro` | build: simulated device |
| `OUT` | `~/loop-build-out` | build: where logs and the screenshot go |
| `VM` | `iossim` | run-in-lima: VM name |

## What is verified

| Step | Fedora 45 arm64 (Lima VM on Apple silicon) | Ubuntu 24.04 | Debian 13 | x86-64 |
|---|---|---|---|---|
| System packages | yes | not yet | not yet | not yet |
| Simulator tool download and checksum | yes | | | |
| iOS 27.0 runtime | yes | | | |
| Swift, xtool, pymobiledevice3, Swift Build | yes | | | |
| iOS SDK from Xcode.app | yes | | | |
| Loop builds (LoopKit `dev`, full scheme) | yes: first build about 2.5 min on 8 cores | | | |
| Loop launches in the simulator | in progress | | | |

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
