#!/usr/bin/env bash
# Prepare a Linux host to build Loop and run it in Apple's iOS Simulator, via x86Sim (x86-64) or Arm64Sim (arm64).
# Idempotent: rerun it any time; finished steps are skipped.
#
#   XCODE_SRC     Xcode.app or Xcode.xip to take the iOS SDK from (required)
#   RUNTIME_BUILD iOS simulator runtime build to install (default 24A434 = iOS 27.0, matching Xcode 27.0's SDK)
#   SIM_DIR       where the simulator tool is unpacked (default ~/sim)
#   SIM_SHA256    expected SHA-256 of the simulator tool's AppImage (default: pinned for the default arm64 release)
#   BUILD_ONLY=1  only what building needs: skip the iOS simulator runtime (8 GB) and Apple's simulator parts
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export DEBIAN_FRONTEND=noninteractive   # before any apt-get: no package questions

XCODE_SRC="${XCODE_SRC:?set XCODE_SRC to an Xcode.app or Xcode.xip}"
[ -e "$XCODE_SRC" ] || { echo "XCODE_SRC=$XCODE_SRC does not exist" >&2; exit 1; }
case "$XCODE_SRC" in /*) ;; *) XCODE_SRC="$PWD/$XCODE_SRC" ;; esac   # the steps below change folder
RUNTIME_BUILD="${RUNTIME_BUILD:-24A434}"
SIM_DIR="${SIM_DIR:-$HOME/sim}"

case "$(uname -m)" in
  aarch64) SIM_REPO=arm64sim/arm64sim; SIM_VER="${SIM_VER:-v0.16.0.5}"; ASSET="arm64sim-${SIM_VER#v}-aarch64.AppImage" ;;
  x86_64)  SIM_REPO=x86sim/x86sim;     SIM_VER="${SIM_VER:-v0.17.0}";   ASSET="x86sim-${SIM_VER#v}-x86_64.AppImage" ;;
  *) echo "unsupported CPU $(uname -m)" >&2; exit 1 ;;
esac
# SHA-256 of the default arm64 release asset (docs/PROVENANCE.md), checked on top of the release's own SHA256SUMS,
# which comes from the same place as the download. No pin for x86Sim yet: set SIM_SHA256 to add one.
if [ "$ASSET" = arm64sim-0.16.0.5-aarch64.AppImage ]; then
  SIM_SHA256="${SIM_SHA256:-0e6e8ce8f8e141a57132dab63714ca6301a76264f50aed6ddd45e4b13c42d295}"
fi

step() { printf '\n== %s\n' "$*"; }

step "System packages"
if command -v dnf >/dev/null; then
  sudo dnf install -y -q openssl3-libs vulkan-loader mesa-vulkan-drivers python3 git curl \
    zip rsync gcc gcc-c++ clang librsvg2-tools poppler-utils libheif-tools libimobiledevice-devel openssl-devel \
    xz-devel zlib-ng-compat-devel libcurl-devel sqlite-devel libuuid-devel ncurses-devel usbmuxd libimobiledevice-utils \
    libxml2_2.13 python3.9-libs   # libxml2.so.2 and libpython3.9 for swift.org's Swift and lldb
elif command -v apt-get >/dev/null; then
  # Separate lines: in `update && install`, set -e would ignore a failed update.
  sudo -E apt-get -o Acquire::ForceIPv4=true update -qq
  sudo -E apt-get -o Acquire::ForceIPv4=true install -y -qq libssl3t64 libvulkan1 mesa-vulkan-drivers python3 python3-venv python3-dev git curl \
    zip rsync build-essential clang librsvg2-bin poppler-utils libheif-examples libimobiledevice-dev libssl-dev \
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
mkdir -p "$SIM_DIR"; cd "$SIM_DIR"
if [ ! -x "squashfs-root/AppRun" ] || [ "$(cat .version 2>/dev/null)" != "$SIM_VER" ]; then
  base="https://github.com/$SIM_REPO/releases/download/$SIM_VER"
  curl -fsSL -o "$ASSET" "$base/$ASSET"
  curl -fsSL -o SHA256SUMS "$base/SHA256SUMS"
  grep " $ASSET\$" SHA256SUMS | sha256sum -c -        # refuse a download that does not match the release
  [ -z "${SIM_SHA256:-}" ] || echo "$SIM_SHA256  $ASSET" | sha256sum -c -   # and the pinned hash, if any
  chmod +x "$ASSET"; rm -rf squashfs-root
  ./"$ASSET" --appimage-extract >/dev/null
  rm -f "$ASSET"                                      # unpacked; the AppImage itself is not needed again
  echo "$SIM_VER" > .version
fi
SIM="$SIM_DIR/squashfs-root/AppRun"

step "Plist tools Loop's build scripts call (plutil, PlistBuddy)"
mkdir -p "$HOME/.local/bin"
install -m 755 "$HERE/tools/plutil" "$HOME/.local/bin/plutil"
sudo install -D -m 755 "$HERE/tools/PlistBuddy" /usr/libexec/PlistBuddy

if [ "${BUILD_ONLY:-0}" = 1 ]; then
  step "iOS runtime: skipped (BUILD_ONLY=1)"
elif ! "$SIM" runtime list ios --json 2>/dev/null | python3 -c "import json,sys; sys.exit(0 if any(r['build'] == sys.argv[1] and r['downloaded'] for r in json.load(sys.stdin)['runtimes']) else 1)" "$RUNTIME_BUILD"; then
  step "iOS runtime $RUNTIME_BUILD (about 8 GB download, 24 GB unpacked; can take a while)"
  "$SIM" runtime fetch "$RUNTIME_BUILD"
fi

if [ "$(uname -m)" = aarch64 ]; then
  # x86Sim's dev setup fetches swift.org's x86-64 Swift when none is on PATH; install the aarch64 build of the same
  # release first, so it is found and used.
  SWIFT_VER="${SWIFT_VER:-6.4.3}"
  SWIFT_DIR="$HOME/.local/swift-$SWIFT_VER"
  step "Swift $SWIFT_VER (aarch64)"
  if [ ! -x "$SWIFT_DIR/usr/bin/swift" ]; then
    url="https://download.swift.org/swift-$SWIFT_VER-release/ubi9-aarch64/swift-$SWIFT_VER-RELEASE/swift-$SWIFT_VER-RELEASE-ubi9-aarch64.tar.gz"
    # Unpack beside it and rename when complete, so an interrupted download is not taken for a finished one.
    rm -rf "$SWIFT_DIR.partial"; mkdir -p "$SWIFT_DIR.partial"
    curl -fsSL "$url" | tar -xz -C "$SWIFT_DIR.partial" --strip-components=1
    rm -rf "$SWIFT_DIR"; mv "$SWIFT_DIR.partial" "$SWIFT_DIR"
  fi
  rm -rf "$HOME/.local/share/x86sim-dev/toolchains/swift-$SWIFT_VER-RELEASE-ubi9"   # an x86-64 one from an earlier run
  echo "export PATH=\"$SWIFT_DIR/usr/bin:\$HOME/.local/bin:\$PATH\"" > "$HOME/.loop-linux-env"
  export PATH="$SWIFT_DIR/usr/bin:$PATH"
  swift --version | head -1
else
  # shellcheck disable=SC2016 # unexpanded on purpose: expanded when build-loop.sh sources the file
  echo 'export PATH="$HOME/.local/bin:$PATH"' > "$HOME/.loop-linux-env"
fi

step "Apple's simulator parts and the iOS SDK from $XCODE_SRC"
[ "${BUILD_ONLY:-0}" = 1 ] || "$SIM" ctl xip applesim "$XCODE_SRC" || echo "applesim: optional, continuing"
"$SIM" dev setup || echo "dev setup: exits non-zero until the SDK below is installed, continuing"
"$SIM" dev setup sdk --xip "$XCODE_SRC"

step "Swift Build (Xcode projects and workspaces need it)"
"$SIM" dev setup swiftbuild

step "Check"
# The phone check reports "FAIL Runtimes" without an iOS runtime, which BUILD_ONLY skips on purpose.
if [ "${BUILD_ONLY:-0}" = 1 ]; then
  echo "(build only: no simulator, so only the build tools are checked)"
else
  "$SIM" check || true
fi
"$SIM" dev status || true
