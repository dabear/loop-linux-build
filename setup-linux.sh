#!/usr/bin/env bash
# Prepare a Linux host to build Loop and run it in Apple's iOS Simulator, via x86Sim (x86-64) or Arm64Sim (arm64).
# Idempotent: rerun it any time; finished steps are skipped.
#
#   XCODE_SRC     Xcode.app or Xcode.xip to take the iOS SDK from (required)
#   RUNTIME_BUILD iOS simulator runtime build to install (default 24A434 = iOS 27.0, matching Xcode 27.0's SDK)
#   SIM_DIR       where the simulator tool is unpacked (default ~/sim)
#   SIM_SHA256    expected SHA-256 of the simulator tool's AppImage (default: pinned for the default arm64 release)
#   BUILD_ONLY=1  only what building needs: skip the iOS simulator runtime (8 GB) and Apple's simulator parts
#                 (installed anyway with LOOP_TESTS=1: Loop's tests run in a simulated iPhone)
#   LOOP_LINUX_MIRROR  where the simulator tool and Swift come from when their upstream download fails (default: this
#                 project's mirror; off: nowhere). The pinned SHA-256 is checked either way (pinned-download.sh)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export DEBIAN_FRONTEND=noninteractive   # before any apt-get: no package questions

XCODE_SRC="${XCODE_SRC:?set XCODE_SRC to an Xcode.app or Xcode.xip (none yet? see ./get-xcode.sh)}"
[ -e "$XCODE_SRC" ] || { echo "XCODE_SRC=$XCODE_SRC does not exist" >&2; exit 1; }
case "$XCODE_SRC" in /*) ;; *) XCODE_SRC="$PWD/$XCODE_SRC" ;; esac   # the steps below change folder
RUNTIME_BUILD="${RUNTIME_BUILD:-24A434}"

# The simulator tool's release, pinned hash and download (shared with get-xcode.sh): sets SIM_DIR, SIM_REPO, SIM_VER, SIM.
. "$HERE/fetch-sim.sh"
[ -n "$SIM_REPO" ] || { echo "unsupported CPU $(uname -m)" >&2; exit 1; }
# Swift's release, pinned hash and download (shared with prepare-tools.sh): sets SWIFT_VER, SWIFT_DIR, SWIFT_PLATFORM.
. "$HERE/fetch-swift.sh"

step() { printf '\n== %s\n' "$*"; }
# The simulator (iOS runtime, Apple's simulator parts) is needed to run Loop in it, or Loop's tests (LOOP_TESTS=1)
NEED_SIM=1
[ "${BUILD_ONLY:-0}" = 1 ] && NEED_SIM=0
[ "${LOOP_TESTS:-0}" = 1 ] && [ "${SKIP_LOOP_TESTS:-0}" != 1 ] && NEED_SIM=1

step "System packages"
if command -v dnf >/dev/null; then
  sudo dnf install -y -q openssl3-libs openssl vulkan-loader mesa-vulkan-drivers python3 git curl \
    zip unzip rsync gcc gcc-c++ clang librsvg2-tools poppler-utils libheif-tools libimobiledevice-devel openssl-devel \
    xz-devel zlib-ng-compat-devel libcurl-devel sqlite-devel libuuid-devel ncurses-devel usbmuxd libimobiledevice-utils \
    libxml2_2.13 python3.9-libs   # libxml2.so.2 and libpython3.9 for swift.org's Swift and lldb
elif command -v apt-get >/dev/null; then
  # Separate lines: in `update && install`, set -e would ignore a failed update.
  sudo -E apt-get -o Acquire::ForceIPv4=true update -qq
  sudo -E apt-get -o Acquire::ForceIPv4=true install -y -qq libssl3t64 libvulkan1 mesa-vulkan-drivers python3 python3-venv python3-dev git curl \
    zip unzip openssl rsync build-essential clang librsvg2-bin poppler-utils libheif-examples libimobiledevice-dev libssl-dev \
    liblzma-dev zlib1g-dev libcurl4-openssl-dev libsqlite3-dev uuid-dev libncurses-dev usbmuxd libimobiledevice-utils
  # libxml2.so for swift.org's Swift: libxml2-16 on Ubuntu 26.04+, libxml2 before
  sudo -E apt-get -o Acquire::ForceIPv4=true install -y -qq libxml2-16 2>/dev/null || sudo -E apt-get -o Acquire::ForceIPv4=true install -y -qq libxml2
else
  echo "!! Neither dnf nor apt-get found: install the packages listed in setup-linux.sh yourself; continuing."
fi

# Loop's build scripts use bash syntax but run as /bin/sh (docs/BLOCKERS.md #1).
if [ "$(basename "$(readlink -f /bin/sh)")" != bash ]; then
  step "/bin/sh -> bash"
  if command -v debconf-set-selections >/dev/null; then
    echo "dash dash/sh boolean false" | sudo debconf-set-selections
    sudo dpkg-reconfigure -f noninteractive dash
  fi
  [ "$(basename "$(readlink -f /bin/sh)")" = bash ] || sudo ln -sf bash /bin/sh
fi

# Ubuntu 24.04+ blocks unprivileged user namespaces, which the simulator uses; lift that instead of a password prompt.
# Not inside Docker: that would change the host's kernel setting (run the container with --privileged instead).
if [ ! -e /.dockerenv ] && [ -e /proc/sys/kernel/apparmor_restrict_unprivileged_userns ] && \
   [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns)" = 1 ]; then
  step "Allow unprivileged user namespaces (Ubuntu AppArmor default)"
  echo "kernel.apparmor_restrict_unprivileged_userns=0" | sudo tee /etc/sysctl.d/60-loop-linux-build-userns.conf >/dev/null
  sudo sysctl -q -p /etc/sysctl.d/60-loop-linux-build-userns.conf
fi

step "Simulator tool $SIM_REPO $SIM_VER"
fetch_sim

step "Plist tools Loop's build scripts call (plutil, PlistBuddy)"
mkdir -p "$HOME/.local/bin"
install -m 755 "$HERE/tools/plutil" "$HOME/.local/bin/plutil"
sudo install -D -m 755 "$HERE/tools/PlistBuddy" /usr/libexec/PlistBuddy

if [ "$NEED_SIM" = 0 ]; then
  step "iOS runtime: skipped (BUILD_ONLY=1)"
elif ! "$SIM" runtime list ios --json 2>/dev/null | python3 -c "import json,sys; sys.exit(0 if any(r['build'] == sys.argv[1] and r['downloaded'] for r in json.load(sys.stdin)['runtimes']) else 1)" "$RUNTIME_BUILD"; then
  step "iOS runtime $RUNTIME_BUILD (about 8 GB download, 24 GB unpacked; can take a while)"
  "$SIM" runtime fetch "$RUNTIME_BUILD"
fi

# Swift: installed here from swift.org with a pinned SHA-256 (docs/VERSIONS.md), so the simulator tool finds it on PATH
# and does not download one itself (unchecked, and on arm64 the x86-64 build). fetch-swift.sh; skipped when it is there
# (as in the tools image on GitHub Actions).
if [ -n "$SWIFT_PLATFORM" ]; then
  step "Swift $SWIFT_VER ($SWIFT_FILE)"
  fetch_swift || exit 1
  rm -rf "$HOME/.local/share/x86sim-dev/toolchains/swift-$SWIFT_VER-RELEASE-ubi9"   # an x86-64 one from an earlier arm64 run
  echo "export PATH=\"$SWIFT_DIR/usr/bin:\$HOME/.local/bin:\$PATH\"" > "$HOME/.loop-linux-env"
  export PATH="$SWIFT_DIR/usr/bin:$PATH"
  swift --version | head -1
else
  echo "warning: no pinned Swift for $(uname -m) $SWIFT_OS: the simulator tool downloads one itself (unchecked)" >&2
  # shellcheck disable=SC2016 # unexpanded on purpose: expanded when build-loop.sh sources the file
  echo 'export PATH="$HOME/.local/bin:$PATH"' > "$HOME/.loop-linux-env"
fi

step "Apple's simulator parts and the iOS SDK from $XCODE_SRC"
[ "$NEED_SIM" = 0 ] || "$SIM" ctl xip applesim "$XCODE_SRC" || echo "applesim: optional, continuing"
"$SIM" dev setup || echo "dev setup: exits non-zero until the SDK below is installed, continuing"
"$SIM" dev setup sdk --xip "$XCODE_SRC"

step "Swift Build (Xcode projects and workspaces need it)"
"$SIM" dev setup swiftbuild

step "Check"
# The phone check reports "FAIL Runtimes" without an iOS runtime, which BUILD_ONLY skips on purpose.
if [ "$NEED_SIM" = 0 ]; then
  echo "(build only: no simulator, so only the build tools are checked)"
else
  "$SIM" check || true
fi
"$SIM" dev status || true
