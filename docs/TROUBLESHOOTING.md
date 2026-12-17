# Troubleshooting

Problems met while making this work, what caused them and what the scripts now do about them.

## Setup

| Symptom | Cause | Fix (already in `setup-linux.sh`) |
|---|---|---|
| `x86sim check`: `FAIL Shared libraries: missing: libcrypto.so.3` | Fedora 45 ships OpenSSL 4 (`libcrypto.so.4`) | installs `openssl3-libs` |
| `warn Graphics (Vulkan): no Vulkan loader` | no Vulkan packages | installs `vulkan-loader` and `mesa-vulkan-drivers`; without a GPU the simulator draws on the CPU (lavapipe) |
| `swift-frontend: qemu-x86_64-static: Could not open '/lib64/ld-linux-x86-64.so.2'` on arm64 | the simulator tool downloads swift.org's **x86-64** Swift when none is installed | installs swift.org's aarch64 Swift first and puts it on `PATH` |
| `swift-build: error while loading shared libraries: libxml2.so.2` | Fedora 45 ships `libxml2.so.16` | installs `libxml2_2.13` (Debian/Ubuntu: `libxml2`) |
| `lldb needs libpython3.9.so.1.0` | swift.org's lldb is linked against Python 3.9 | installs `python3.9-libs` (only lldb needs it) |
| xtool build: `'lzma.h' file not found` | missing development headers | installs `xz-devel`, `zlib-ng-compat-devel`, `libcurl-devel`, `sqlite-devel`, `libuuid-devel`, `ncurses-devel` |
| `WARNING: zip / cc / pdftocairo / heif-convert is missing` | missing tools for app packaging and asset catalogs | installs `zip`, `gcc`, `clang`, `poppler-utils`, `libheif-tools`, `librsvg2-tools` |
| `libimobiledevice 1.3.0 ... is too old for xtool: it needs 1.4.0 or newer` | Ubuntu 24.04 and Debian 13 ship 1.3.0 | use Ubuntu 26.04+ or Fedora 41+ (the Docker image is Ubuntu 26.04) |
| Ubuntu 26.04: `Package 'libxml2' has no installation candidate` | renamed to `libxml2-16` | `setup-linux.sh` tries `libxml2-16`, then `libxml2` |
| `== 4. pymobiledevice3 in a venv` then `error: "/usr/bin/python3.14" failed` | Ubuntu ships Python's venv module separately | installs `python3-venv` and `python3-dev` |
| `dev setup` exits 1 with "toolchain ready except the iOS SDK" | expected: the SDK is the next step | the script continues to `dev setup sdk` |
| The 8 GB iOS runtime downloads again on every run | the "already installed" check read the wrong JSON shape | fixed: reads `runtimes[].downloaded` |
| 7-Zip prints `ERROR: Dangerous link via another link was ignored` while unpacking the runtime | symlinks inside Apple's runtime image | harmless so far: the runtime installs and the check passes |

## Docker

| Symptom | Cause | Fix |
|---|---|---|
| Package installs in the container crawl (hundreds of KB/s) while the server itself downloads fast | Docker's bridge network, for example behind a VPN interface with a smaller MTU | `build-in-docker.sh` (also used by `build-on-server.sh`) uses `--network host` for both `docker build` and `docker run` |
| `error: your user may not use Docker` | your user is not in the `docker` group | `sudo usermod -aG docker $USER`, log out and in again, run it again |
| `error: Docker is not running or not reachable` | the Docker service is stopped | `sudo systemctl start docker` (or start Docker Desktop) |
| A run fails in setup after updating these scripts | leftovers from an older version in the volume | `docker volume rm loop-linux-home` and run again (the setup starts from scratch) |
| `error: signing files or folders are inside this project's folder` | a `.p12`, `.mobileprovision`, `.ipa`, `cert.password` or a `signing` folder in the folder that is copied into the image and to servers | move them outside it ([Signed builds for a real iPhone](SIGNING.md)) |
| `could not pull …` with `LOOP_IMAGE` set | the image name or tag is wrong, or the registry needs a login (`docker login ghcr.io`) | fix it, or unset `LOOP_IMAGE` to build the image locally |
| `get.sh`: `could not update ~/loop-linux-build: files were changed there` | you edited the scripts in that clone | `git -C ~/loop-linux-build stash` (or move the folder away) and run again |
| apt downloads at a few hundred KB/s although the network is fast | IPv6 to Ubuntu's archive much slower than IPv4 on that network (measured: 1.7 vs 36 MB/s) | the Dockerfile and `setup-linux.sh` make apt use IPv4 |

## Building Loop

| Symptom | Cause | Fix |
|---|---|---|
| Build fails after about a minute; `build.log` has `clang dependency scanning failure ... 'Too many open files'` and `could not build module` | containers start with a soft limit of 1024 open files; the module cache needs more | `build-in-docker.sh` runs the container with `--ulimit nofile=524288:524288`, and `build-loop.sh` raises its own soft limit |
| A script phase fails with `shopt: not found`, `Bad substitution` or `pushd: not found` | `/bin/sh` is `dash` (Debian, Ubuntu); Loop's scripts need bash | `setup-linux.sh` switches `/bin/sh` to bash without prompting (debconf) |
| `plutil: command not found` or `/usr/libexec/PlistBuddy: No such file` | macOS-only tools | installed from `tools/` by `setup-linux.sh` |
| Build fails in "Capture Build Details": `popd: .: invalid argument` | Loop's `capture-build-details.sh` runs `popd .`; macOS's bash 3.2 ignores the argument, bash 5 rejects it | `loop-fixes.sh` changes it to `popd` (worth fixing in Loop itself) |
| `no build details from this project in …/BuildDetails.plist` | Loop's "Capture Build Details" did not run the hook `loop-fixes.sh` adds (Loop changed that script, or the phase did not run) | nothing breaks: the app is built as usual, without the `loop-linux-build-*` keys; report it |
| Bundle ID is `com..loopkit.Loop` | Loop builds it from your Apple team ID, which is empty here | `build-loop.sh` sets `MAIN_APP_BUNDLE_IDENTIFIER=com.linuxbuild.loopkit` |
| `install`: `Unable to lookup in current state: Shutdown`, or `launch: No such file or directory` | device commands act on the default device unless told otherwise | `build-loop.sh` runs them as `x86sim --phone NAME ...` |
| Install runs before the phone has booted | `start --wait` can return while the phone is still starting | `build-loop.sh` also runs `wait home` |

More entries are added as the Loop build is tested. See also [BLOCKERS.md](BLOCKERS.md), a review of Loop's targets
against the simulator tool's documented limits, written before the first build.

## Free up disk space

A first build uses about 60 GB. What takes the space, and how to remove it (each can be downloaded or built again by
the next run):

| What | About | Remove with |
|---|---|---|
| Docker volume with the toolchain, Loop's source and build | 30 to 40 GB | `docker volume rm loop-linux-home` |
| Docker image | 2 to 3 GB | `docker rmi loop-linux-build` |
| Old Docker images and build cache from earlier versions | varies | `docker image prune` (only unused images) |
| Xcode | 10 GB (`Xcode.app`) or 3.5 GB (`.xip`) | delete it from `~/xcode` or `~/Downloads` (the next build stops and asks for it) |
| Results | about 100 MB | `rm -r ~/loop-linux-build/out` |
| Native setup (no Docker) | 30 to 40 GB | `rm -rf ~/sim ~/.local/share/x86sim ~/.local/share/x86sim-dev ~/.local/swift-* ~/src/LoopWorkspace` |
| Mac VM (Lima) | up to 250 GB disk image, grows as used | `limactl delete --force iossim` |
| Simulator phone on the Mac | about 1 GB | the `xcrun simctl delete …` command `run-in-apple-simulator.sh` prints |

`docker system df` shows what Docker uses.

