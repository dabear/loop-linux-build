# How it works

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

## Safety note and build details

**The note.** Every build (simulator and device, every route: Docker, server, native, GitHub Actions) prints this at
its start and end, saves it as `out/SAFETY-NOTICE.txt` next to the results, and GitHub Actions puts it in the run
summary and the artifact:

> This Loop was built with a toolchain that neither Apple nor LoopKit has validated (x86Sim and Swift on Linux).
> Test it before you rely on it. This is not medical advice: talk to your care team about any change to your therapy.

Device builds print their longer warning as well. `run-in-apple-simulator.sh` prints the note too, with the app's
SHA-256, and reminds you that the Simulator runs the app's code as your user.

**Build details in the app.** The app looks exactly like any Loop build: its name, icon and screens are not changed.
For traceability the build records where it came from in Loop's own build details, the `BuildDetails.plist` that
Loop's "Capture Build Details" build phase writes into the app:

| Key | Example |
|---|---|
| `loop-linux-build-toolchain` | `x86Sim v0.17.0, Swift 6.4.3` |
| `loop-linux-build-workspace-url`, `-branch`, `-commit` | the LoopWorkspace URL (without any credentials), branch, full commit |
| `loop-linux-build-date` | `2026-12-17T12:00:00Z` (UTC) |
| `loop-linux-build-ci-run` | the GitHub Actions run's link, when built there |
| `com-loopkit-LoopWorkspace-git-branch` (Loop's key) | the branch, which Loop's script leaves empty on the detached checkout |
| `com-loopkit-Loop-xcode-version` (Loop's key) | the SDK's Xcode build, then `(Linux: x86Sim v0.17.0, Swift 6.4.3)` |

`loop-fixes.sh` adds this to Loop's `capture-build-details.sh`, so it is written during the build, before the app is
signed. The build prints what ended up in the app; if Loop's script changes so that the hook cannot run, the build says
so and goes on.

## Loop's unit tests (optional)

`LOOP_TESTS=1` runs Loop's unit tests (`LOOP_TEST_TARGETS`, default `LoopTests LoopKitTests`, both in the
`LoopWorkspace` scheme) after the build: x86Sim's `xcodebuild test` in a simulated iPhone, as Xcode runs them in
Apple's Simulator. The result is in `out/loop-tests.txt`, the log in `out/test.log`; failing tests fail the run (the
simulator app is still in `out/`). For device builds they are the gate described above.

**Off by default, and not verified.** x86Sim runs tests only inside a booted simulated phone. The default Docker build
and every device build are build-only: they have no iOS runtime and no phone. `LOOP_TESTS=1` therefore also installs
the iOS runtime (about 8 GB to download, 24 GB unpacked; on GitHub's standard runners that may not fit) and boots a
phone. Booting a phone in a container, and Loop's tests under x86Sim, have not been tried yet
([What is verified](#what-is-verified)). Until they have, a build does not run them unless asked, and says so.
`SKIP_LOOP_TESTS=1` never runs them, also when `LOOP_TESTS=1` is set, and says that in the output and summary.

## What is verified

Verified on GitHub on 2026-12-17 ([run 1](https://github.com/dabear/loop-linux-build/actions/runs/50142385350),
[run 2](https://github.com/dabear/loop-linux-build/actions/runs/50143526241)): "1 · Get Xcode" took Xcode 27.0
(27A266a) from GitHub's `xcode-27` macOS runner, checked it is Apple's (Gatekeeper, signature chain to Apple Root CA,
team 59GAB85EFG) and cached it (2.4 GB) in about 5 minutes, with no Apple ID; "2 · Build Loop" built Loop on a standard
Linux runner in Docker (354 s for Loop itself) and the downloaded app ran in Apple's Simulator on a Mac. Both are free in
a public repository.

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

Signed device builds are tested only with stand-ins so far (`tests/signing-flow.sh`, 47 checks, on a Mac;
`tests/match-flow.sh`, 64 checks, on Linux or a Mac, for the browser-build secrets with fastlane match); a real device
build, real signing and a real fastlane match run are not yet verified ([details](SIGNING.md#signed-builds-for-a-real-iphone)).

Tested only with stand-ins (`tests/safeguards-flow.sh`, on Linux or a Mac): the safety note, the build details in the
app (with a minimal copy of Loop's `capture-build-details.sh`), the test step and the device gate, the signing-file
check, `LOOP_IMAGE`, `get.sh`'s choice of version, the image tag, and the workflows' cache check, artifact names and
summary. Also with stand-ins (`tests/downloads-flow.sh`): the mirror fallback of the pinned downloads, the check for
Apple software in the images, and the tools image's tag and push logic. **Not yet verified for real**: the build
details in a real Loop build, Loop's unit tests under x86Sim, the two GitHub workflows end to end (GitHub Container
Registry, the schedule, the cache lifetime), building the tools image (`prepare-tools.sh` in `docker build`) and a
build in it, and a tagged release for `get.sh` (none exists yet, so it uses main).

## Licenses and Apple's terms

- **This repository's own files** are scripts and documentation. There is no license file yet; until one is added,
  ask before reusing them.
- **x86Sim and Arm64Sim** are GPL-3.0-or-later. Darling is GPL-3.0. They are downloaded from their own releases, not
  included here.
- **Apple's software** (the iOS SDK inside Xcode and the simulator runtimes) is never included in or redistributed by
  this repository; the scripts download it from Apple or take it from your own Xcode. Apple's Xcode and SDK license
  allows use on **Apple-branded computers**. Running the SDK on non-Apple hardware is outside those terms. A Linux VM
  on a Mac (Option A) stays on Apple hardware, which is our reading, not legal advice. Read Apple's license yourself
  and decide; x86Sim's README says the same.
- **Loop** is MIT-licensed (LoopKit). Its source is cloned from LoopKit, not included here.
