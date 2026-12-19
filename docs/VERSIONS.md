# Pinned versions

Everything the build downloads is pinned to the version that was verified, with a checksum wherever one exists.
Verified together on 2026-12-17: a clean Docker build on Ubuntu 26.04 x86-64, the app run in Apple's Simulator.

| What | Pinned to | Where |
|---|---|---|
| Docker base image | `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd` | `Dockerfile` |
| Ubuntu packages (Docker) | Ubuntu snapshot archive `20261217T120000Z` (`APT::Snapshot`), so apt installs exactly that day's versions | `Dockerfile` (`APT_SNAPSHOT`) |
| x86Sim (x86-64) | `v0.17.0`, AppImage SHA-256 `062efce75951d68cb22ee7e0d739a4c9eddebea075787af0a09dfaccdeb56ee2` | `fetch-sim.sh` |
| Arm64Sim (arm64) | `v0.16.0.5`, AppImage SHA-256 `0e6e8ce8f8e141a57132dab63714ca6301a76264f50aed6ddd45e4b13c42d295` | `fetch-sim.sh` |
| Swift, Ubuntu 26.04 x86-64 | `6.4.3`, SHA-256 `0e408a922a6f00955cbc61ef7a1c40cee3bdbbecb7d50b98ad9aa3b943045613` | `fetch-swift.sh` |
| Swift, Ubuntu 26.04 arm64 | `6.4.3`, SHA-256 `5113532a8a9a915fb492c070270ae56eec9e2519f25f94e4742514320a8276b4` | `fetch-swift.sh` |
| Swift, Fedora arm64 (UBI 9 build) | `6.4.3`, SHA-256 `49b07ec01f262f6f981cb8efd24dfa2fdb972746cdfa4edb8ebd9d4e4ec4b780` | `fetch-swift.sh` |
| Mirror of the five files above | release `pins-2026-12-17` of `dabear/loop-linux-build-cache` ([below](#the-mirror)) | `pinned-download.sh` (`LOOP_LINUX_MIRROR_DEFAULT`) |
| iOS simulator runtime | iOS 27.0, build `24A434` (only for simulator runs on Linux) | `setup-linux.sh` (`RUNTIME_BUILD`) |
| Xcode (for the iOS SDK) | 27.0 (`27A266a`); other versions in [the table below](#xcode-builds) | `get-xcode.sh` (`XCODE_VERSION`), workflows, `.github/scripts/xcode-app.sh` |
| x86Sim's own parts (xtool, its Swift compiler changes, pymobiledevice3, Swift Build) | pinned by x86Sim per release, so fixed by the release above | x86Sim's `tools/dev/pins.toml` |
| GitHub Actions | `actions/checkout`, `actions/cache`, `actions/upload-artifact` by commit SHA (their v4 on 2026-12-17) | `.github/workflows/*.yml` |
| fastlane (signed builds with the Loop browser-build secrets only) | `2.240.1`, as LoopWorkspace's `Gemfile.lock`; its dependencies are resolved by `gem` at install time, not pinned | `.github/workflows/build-loop.yml` (`FASTLANE_VERSION`) |
| Docker images on GitHub Actions | `ghcr.io/<owner>/loop-linux-build:<tag>`, the tag a hash of the `Dockerfile`, `*.sh` and `tools/` (so it follows the pins above); the tools image `…:tools-<tag>`, a hash of that tag and `Dockerfile.tools` | `.github/scripts/loop-image.sh` |
| These scripts, through `get.sh` | the latest release tag of this repository (main while there is none), or `LOOP_LINUX_BUILD_REF` | `get.sh` |

**Loop itself** follows `LOOP_BRANCH` (default `dev`), so recurring builds get Loop's latest changes; the build says so,
and records the exact commit in `revision.txt` and in the app's build details. For an exact rebuild, set
`LOOP_COMMIT`. Last LoopWorkspace commit verified with these versions: `b5bcc62` ("Update submodules to
dev (#626)").

## Xcode builds

**1 · Get Xcode** (source `github-macos-runner`) takes Xcode from GitHub's macOS runner (label `xcode-27`, image
"macOS 27") only if its build number (`ProductBuildVersion` in `Contents/version.plist`) is the one below. Another
build, or a version not in the table, stops the run. Build Loop uses the same table for the cache key
`xcode-app-<version>-<build>`.

| Xcode | Build | On the runner |
|---|---|---|
| **27.0** (pinned, the default) | `27A266a` | `/Applications/Xcode_27.app` |
| 27.1 | `27A9275` | `/Applications/Xcode_27.1.app` (the runner's default Xcode) |
| 27.2 | `27B52` | |
| 27.3 | `27C47` | |

The table is in `.github/scripts/xcode-app.sh` (`pinned_build_for`); change both together. Only 27.0 has been
verified with the build; the others are there so a run with them stops at a clear check rather than with a wrong Xcode.

## The mirror

An upstream release can disappear. So the five pinned downloads above (the simulator tools' AppImages and the Swift
archives) are kept, byte for byte, as release `pins-2026-12-17` of the public repository
[dabear/loop-linux-build-cache](https://github.com/dabear/loop-linux-build-cache), with the source of the GPL-3.0
AppImages next to them. No Apple software is, or will ever be, in it. Its README lists each file with its upstream
URL, version, license and SHA-256.

`fetch-sim.sh` and `fetch-swift.sh` (through `pinned-download.sh`) download each file from its upstream URL first. Only
if that download fails (not if the file's checksum is wrong) they try
`https://github.com/dabear/loop-linux-build-cache/releases/download/pins-2026-12-17/<file>`. The file must match the
same pinned SHA-256 either way, and the output says where it came from ("downloaded from upstream" or "from mirror").
A file with no pinned SHA-256 (another `SIM_VER` without `SIM_SHA256`) never comes from the mirror.

- `LOOP_LINUX_MIRROR=<base URL>`: another mirror; the file is fetched as `<base URL>/<file name>`.
- `LOOP_LINUX_MIRROR=off`: no mirror.

## Updating a pin

1. Change one pin at a time (the version and its checksum together), never only the version. A new x86Sim or Arm64Sim
   release is a new trust decision: check its provenance again first (as in [PROVENANCE.md](PROVENANCE.md)).
2. Get the checksum from the publisher (`SHA256SUMS` of the release, or download the file and `sha256sum` it) and,
   for Swift, check the `.sig` signature swift.org publishes next to each download.
3. Run a clean build (`docker volume rm loop-linux-home` first) and run the app in Apple's Simulator.
4. Update this file, with the date.
5. For a new AppImage or Swift archive: put it in the mirror's `pins.txt`, run its workflow with the tag
   `pins-<that date>`, and set that release in `pinned-download.sh` (`LOOP_LINUX_MIRROR_DEFAULT`) and above.

Native setups (not Docker) install system packages from the host's own package archive, which is not pinned.
