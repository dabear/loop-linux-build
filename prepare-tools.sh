#!/usr/bin/env bash
# The tools image (Dockerfile.tools; GitHub Actions builds it, .github/scripts/loop-image.sh): runs once when that image
# is built, as the builder user, everything setup-linux.sh installs that needs no Xcode, so a build only adds the iOS
# SDK from Xcode and builds Loop (setup-linux.sh skips what is here already):
#   1. the simulator tool: the pinned AppImage, checked and unpacked to ~/sim (fetch-sim.sh)
#   2. Swift: the pinned swift.org archive, checked and unpacked to ~/.local/swift-<version> (fetch-swift.sh)
#   3. the steps of `x86sim dev setup` before its Darwin SDK step: x86Sim's swift-frontend, xtool (built from source,
#      about 7 minutes), rcodesign, ipsw, pymobiledevice3. The SDK step needs Xcode, so `dev setup` ends with exit 1
#      here, as in setup-linux.sh before the SDK is there; xtool is checked instead.
#   4. Swift Build (`x86sim dev setup swiftbuild`) and CocoaPods (`x86sim dev setup cocoapods`), which need no SDK either
# x86Sim pins the versions and checksums of what it installs (its tools/dev/pins.toml). No Apple software is downloaded:
# no Xcode, SDK or simulator runtime (.github/scripts/no-apple-software.sh checks the image before it is pushed).
set -euo pipefail
ulimit -n "$(ulimit -Hn)" 2>/dev/null || true   # Swift builds open many files at once
HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "error: $*" >&2; exit 1; }
step() { printf '\n== %s\n' "$*"; }
[ "$(id -u)" != 0 ] || die "run this as the builder user, not as root (the tools go into its home folder)"
# shellcheck source=fetch-sim.sh
. "$HERE/fetch-sim.sh"
# shellcheck source=fetch-swift.sh
. "$HERE/fetch-swift.sh"

step "1. Simulator tool $SIM_REPO $SIM_VER"
fetch_sim || exit 1

step "2. Swift $SWIFT_VER (${SWIFT_FILE:-none pinned for this system})"
fetch_swift || exit 1
export PATH="$SWIFT_DIR/usr/bin:$HOME/.local/bin:$PATH"
swift --version | head -1

step "3. x86Sim's dev toolchain, without Xcode"
rc=0
"$SIM" dev setup || rc=$?
echo "(x86sim dev setup: exit $rc; 1 is expected: its Darwin SDK step needs Xcode, which a build adds)"
"$HOME/.local/bin/xtool" --version || die "x86sim dev setup did not install xtool (see its output above)"

step "4. Swift Build and CocoaPods"
"$SIM" dev setup swiftbuild
"$SIM" dev setup cocoapods || echo "warning: CocoaPods did not install here; a build's setup installs it"

step "Clean up"
# xtool's build folder (it runs from its installed copy); x86Sim keeps the source to rebuild it when Swift changes
rm -rf "$HOME"/.cache/omarchy-apple-dev/xtool-*/.build
du -sh "$HOME" 2>/dev/null || true

step "Status"
"$SIM" dev status || true
