# Reference

All settings, what each script does, and the files in this repository.

## Settings you can change

Set these as environment variables before a script, for example `LOOP_BRANCH=main ./build-loop.sh`. `build-in-docker.sh`
passes the setup and build settings below into the container when they are set.

The old names `LOOP_REPO` (now `LOOP_WORKSPACE`) and `LOOP_REF` (now `LOOP_BRANCH`) still work.

| Variable | Default | Used by |
|---|---|---|
| `XCODE_SRC` | searched (run-on-linux, build-in-docker) | setup: `Xcode.app` or `Xcode.xip` to take the SDK from |
| `XCODE_FROM` | (none) | run-on-linux, build-in-docker: `user@mac` to copy Xcode from |
| `APPLE_ID`, `APPLE_ID_PASSWORD` or `APPLE_ID_PASSWORD_FILE`, `APPLE_2FA_CODE`, `ACCEPT_APPLE_TERMS` | (none) | get-xcode: see [Get Xcode from Apple](XCODE.md#get-xcode-from-apple-one-off) |
| `XCODE_VERSION`, `XCODE_DIR` | `27.0`, `~/xcode` | get-xcode: Xcode version to download, and where to |
| `NATIVE` | `0` | get.sh: `1` sets up on the computer itself even when Docker is installed |
| `LOOP_LINUX_BUILD_REF` | the latest release tag (main if none) | get.sh: the version of these scripts: a tag, a branch or a commit |
| `LOOP_IMAGE` | (none: built here) | build-in-docker, get-xcode `--docker`: a prebuilt image of this project to use instead of building one |
| `LOOP_VOLUME` | `loop-linux-home` | build-in-docker: the Docker volume for the container's home folder; `none`: no volume, nothing kept between runs (GitHub Actions) |
| `LOOP_LINUX_MIRROR` | this project's mirror release | setup, get-xcode: where the simulator tool and Swift come from when their upstream download fails; `off`: nowhere ([the mirror](VERSIONS.md#the-mirror)) |
| `LOOP_TESTS`, `SKIP_LOOP_TESTS` | `0`, `0` | setup and build: `1` runs Loop's unit tests in a simulated iPhone; `SKIP_LOOP_TESTS=1` never runs them ([Loop's unit tests](HOW-IT-WORKS.md#loops-unit-tests-optional)) |
| `LOOP_TEST_TARGETS` | `LoopTests LoopKitTests` | build: the test targets to run |
| `CI_RUN_URL` | the GitHub Actions run, if any | build: the CI run link recorded in the app's build details |
| `RUNTIME_BUILD` | `24A434` (iOS 27.0) | setup: simulator runtime; match it to your Xcode's iOS version |
| `SIM_VER` | pinned release | setup: simulator tool version |
| `SIM_SHA256` | pinned for the default arm64 release | setup: expected SHA-256 of the simulator tool's AppImage |
| `SIM_DIR` | `~/sim` | setup and build: where the simulator tool is unpacked |
| `LOOP_WORKSPACE` | LoopKit's LoopWorkspace | build: git URL (use your fork to build your own changes) |
| `LOOP_BRANCH` | `dev` | build: branch or tag |
| `LOOP_COMMIT` | (latest of the branch) | build: an exact LoopWorkspace commit, for a reproducible rebuild |
| `SWIFT_VER`, `SWIFT_SHA256` | `6.4.3`, pinned | setup: Swift from swift.org and its checksum ([pinned versions](VERSIONS.md)) |
| `APT_SNAPSHOT` | `20261217T120000Z` | Docker image build argument: Ubuntu's package snapshot |
| `SCHEME` | `LoopWorkspace` | build: Xcode scheme |
| `BUILD_SETTINGS` | deployment targets, bundle ID | build: `KEY=VALUE` build settings (replaces the defaults) |
| `PHONE`, `MODEL` | `loop`, `iPhone 17 Pro` | build: simulated device |
| `OUT` | `~/loop-build-out` | build: where logs and the screenshot go |
| `BUILD_ONLY` | `0` (`1` in build-in-docker) | setup and build: `1` skips the iOS runtime and the simulator run, and only builds |
| `BUILD_TARGET`, `DEVICE_BUILD_ACK`, `SIGNING_DIR`, `TEAM_ID`, `MAIN_APP_BUNDLE_IDENTIFIER` | `simulator`, (none) | build, build-in-docker, build-on-server, run-on-linux: a signed device build, see [Signed builds for a real iPhone](SIGNING.md#signed-builds-for-a-real-iphone) |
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
3. Downloads the simulator tool's AppImage from its GitHub release (or, if that download fails, from
   [the mirror](VERSIONS.md#the-mirror)), **checks its SHA-256** against the hash pinned in `fetch-sim.sh` (and, from
   the release, against its `SHA256SUMS`), and unpacks it to `~/sim`.
4. Installs `tools/plutil` to `~/.local/bin` and `tools/PlistBuddy` to `/usr/libexec/PlistBuddy`, where Loop's build
   scripts call them.
5. Downloads the iOS simulator runtime (default iOS 27.0, build `24A434`) from Apple's public catalogue.
6. Installs swift.org's Swift for this system, pinned with its SHA-256 (`fetch-swift.sh`; the mirror if swift.org
   fails), so the simulator tool does not fetch an unchecked one (on arm64, the x86-64 one).
7. Runs the simulator tool's own setup: xtool (built from source), rcodesign, ipsw, pymobiledevice3, then extracts the
   iOS SDK from your Xcode and registers it with Swift.
8. Prints a health check.

### `build-loop.sh`

1. Clones [LoopKit/LoopWorkspace](https://github.com/LoopKit/LoopWorkspace) with its submodules into
   `~/src/LoopWorkspace`, or updates it. Updating replaces files changed there (by the last run's fixes and build);
   to build your own changes, push them to a fork and set `LOOP_WORKSPACE`.
2. Applies `loop-fixes.sh` to the clone (see [TROUBLESHOOTING.md](TROUBLESHOOTING.md#building-loop)), and
   writes the [build details](HOW-IT-WORKS.md#safety-note-and-build-details) for the app.
3. Builds the `LoopWorkspace` scheme for the simulator with `x86sim dev build`. The log goes to `build.log`. The
   app's bundle ID is set to `com.linuxbuild.loopkit.Loop`, since there is no Apple team ID to build it from.
4. With `LOOP_TESTS=1`: runs Loop's unit tests ([Loop's unit tests](HOW-IT-WORKS.md#loops-unit-tests-optional)).
5. Creates a simulated iPhone (`iPhone 17 Pro`) the first time, starts it and waits for its home screen (the first
   boot is slow when the screen is drawn on the CPU).
6. Installs and launches Loop, waits, takes a screenshot and saves Loop's log.

It prints the [safety note](HOW-IT-WORKS.md#safety-note-and-build-details) at the start and the end. With `BUILD_TARGET=device`,
steps 3, 5 and 6 are replaced by a Release build for real iPhones and `sign-loop.sh`, which signs it into `Loop.ipa`
([Signed builds for a real iPhone](SIGNING.md#signed-builds-for-a-real-iphone)); the tests, if asked for, run first.

## Files in this repository

| File | What it is |
|---|---|
| `get.sh` | On Linux: one-line install; clones or updates this repository at its latest release, then runs `build-in-docker.sh` (Docker) or `run-on-linux.sh` |
| `build-in-docker.sh` | On Linux with Docker: setup and build in a container, results in `out/` |
| `Dockerfile` | Ubuntu 26.04 image with the packages and the scripts baked in, used by `build-in-docker.sh` |
| `safety.sh` | The safety note, `SAFETY-NOTICE.txt`, the CI run link, and the check for signing files in this folder |
| `find-xcode.sh` | Finds Xcode (or copies it from a Mac) and checks CPU, memory and disk, for `build-in-docker.sh` and `run-on-linux.sh` |
| `get-xcode.sh` | One-off, run by you: downloads `Xcode.xip` from Apple with your Apple ID into `~/xcode` (natively or `--docker`) |
| `fetch-sim.sh` | Downloads, checks and unpacks the simulator tool; used by `setup-linux.sh`, `get-xcode.sh` and `prepare-tools.sh` |
| `fetch-swift.sh` | Downloads, checks and unpacks swift.org's Swift; used by `setup-linux.sh` and `prepare-tools.sh` |
| `pinned-download.sh` | A download checked against its pinned SHA-256, from upstream or else [the mirror](VERSIONS.md#the-mirror); used by the two above |
| `Dockerfile.tools`, `prepare-tools.sh` | GitHub Actions: the tools image, the base image with Swift, the simulator tool and x86Sim's dev tools installed ([The Docker images](GITHUB-ACTIONS.md#the-docker-images)) |
| `run-on-linux.sh` | On Linux: finds Xcode, then runs `setup-linux.sh` and `build-loop.sh`, unattended |
| `setup-linux.sh` | Prepares a Linux machine: packages, the simulator tool, the iOS runtime, Swift, the iOS SDK |
| `loop-fixes.sh` | Applies small, listed Linux-compatibility fixes to Loop's cloned source (today: one), and the hook that records the build details |
| `build-loop.sh` | Gets Loop's source, builds it, starts a simulated iPhone, installs and launches Loop, takes a screenshot |
| `build-on-server.sh` | On a Mac: builds on a Linux server in Docker, downloads the app, runs it in the Mac's Simulator |
| `device-build.sh` | Device builds: the opt-in, the warning and the signing input checks, for the build scripts |
| `sign-loop.sh` | Signs a device build of Loop with your certificate and profiles into `Loop.ipa`, with checks before and after |
| `tools/loop-signing.py` | Profile matching, entitlement checks and signature read-back for `sign-loop.sh` |
| `run-in-apple-simulator.sh` | On a Mac: installs a simulator build on a freshly erased iPhone in Apple's Simulator, launches it, takes a screenshot |
| `run-in-lima.sh` | On a Mac: creates a Fedora Linux VM with [Lima](https://lima-vm.io), builds Loop in it, then runs it in the Mac's Simulator |
| `tools/plutil`, `tools/PlistBuddy` | Small Python stand-ins for two macOS tools that Loop's build scripts call |
| `tests/run.sh` | Compares the stand-ins with Apple's real tools (run on a Mac) |
| `tests/get-xcode-flow.sh` | Tests `get-xcode.sh` and the "no Xcode" stops with stand-ins (no Apple sign-in, no network) |
| `tests/signing-flow.sh` | Tests device builds and signing with a throwaway certificate and stand-ins (on a Mac; no Apple credentials) |
| `tests/safeguards-flow.sh` | Tests the safety note, build details, test step, signing-file check, `LOOP_IMAGE`, `get.sh` and the workflows' logic with stand-ins |
| `tests/match-flow.sh` | Tests signed builds with the Loop browser-build secrets: fake secrets, stand-ins for `fastlane`, `gh` and `openssl` (no Apple, GitHub or fastlane) |
| `.github/scripts/match-signing.sh` | GitHub Actions: checks the Loop browser-build secrets, fetches the certificate and profiles with fastlane match (read-only) into `SIGNING_DIR` |
| `.github/match/Fastfile` | The one fastlane lane `match-signing.sh` runs: LoopWorkspace's `match` call, read-only |
| `.github/workflows/` | **1 · Get Xcode (one time)** and **2 · Build Loop** ([docs/GITHUB-ACTIONS.md](GITHUB-ACTIONS.md)) |
| `.github/scripts/loop-image.sh` | GitHub Actions: the Docker images (base and tools) in GitHub Container Registry, tagged by a hash of what goes into them |
| `.github/scripts/no-apple-software.sh` | GitHub Actions: checks every path in an image for Apple software before it is pushed |
| `tests/downloads-flow.sh` | Tests the pinned downloads and the mirror fallback, the Apple-software check and the tools image's tag and push logic, with stand-ins for `curl` and `docker` |
| `.github/scripts/xcode-app.sh` | GitHub Actions: Xcode.app from GitHub's macOS runner: the table of pinned builds, the build and signature checks, packing it for the cache and unpacking it on Linux |
| `tests/xcode-app-flow.sh` | Tests `xcode-app.sh` with a fake Xcode.app and stand-ins for `spctl` and `codesign` |
| `docs/` | The documentation pages: [index](../README.md#more-documentation) |
