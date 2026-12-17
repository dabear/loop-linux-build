#!/usr/bin/env bash
# Build Loop on Linux for the iOS simulator and run it in Apple's simulator runtime (x86Sim / Arm64Sim).
# Run setup-linux.sh once first. Rerunnable: it updates the checkout and rebuilds.
#
#   LOOP_REPO  git URL of LoopWorkspace (default LoopKit's)
#   LOOP_REF   branch or tag to build (default dev)
#   SRC        checkout folder (default ~/src/LoopWorkspace)
#   SCHEME     Xcode scheme (default LoopWorkspace)
#   PHONE      simulator device name (default loop), MODEL its model (default "iPhone 17 Pro")
#   OUT        where logs and the screenshot go (default ~/loop-build-out)
set -euo pipefail

LOOP_REPO="${LOOP_REPO:-https://github.com/LoopKit/LoopWorkspace.git}"
LOOP_REF="${LOOP_REF:-dev}"
SRC="${SRC:-$HOME/src/LoopWorkspace}"
SCHEME="${SCHEME:-LoopWorkspace}"
PHONE="${PHONE:-loop}"
MODEL="${MODEL:-iPhone 17 Pro}"
OUT="${OUT:-$HOME/loop-build-out}"
# Build settings passed to the build; defaults match Loop's own minimums (docs/BLOCKERS.md #13).
# MAIN_APP_BUNDLE_IDENTIFIER: Loop builds it from your Apple team ID, empty here (it would give "com..loopkit").
BUILD_SETTINGS="${BUILD_SETTINGS:-IPHONEOS_DEPLOYMENT_TARGET=17.6 WATCHOS_DEPLOYMENT_TARGET=10.6 MAIN_APP_BUNDLE_IDENTIFIER=com.linuxbuild.loopkit}"
SIM="${SIM:-$HOME/sim/squashfs-root/AppRun}"
. "$HOME/.loop-linux-env"   # written by setup-linux.sh: Swift (on arm64) and the plutil stand-in

step() { printf '\n== %s\n' "$*"; }
mkdir -p "$OUT"

step "Source: $LOOP_REPO @ $LOOP_REF"
if [ ! -d "$SRC/.git" ]; then
  git clone --branch "$LOOP_REF" --recurse-submodules "$LOOP_REPO" "$SRC"
else
  git -C "$SRC" fetch --quiet origin "$LOOP_REF"
  git -C "$SRC" checkout --quiet --detach FETCH_HEAD
  git -C "$SRC" submodule update --init --recursive --quiet
fi
git -C "$SRC" log -1 --format='%h %s' | tee "$OUT/revision.txt"

step "Linux fixes to Loop's source"
"$(cd "$(dirname "$0")" && pwd)/loop-fixes.sh" "$SRC"

step "Build (scheme $SCHEME, simulator)"
start=$(date +%s)
# shellcheck disable=SC2086 # BUILD_SETTINGS is a list of KEY=VALUE words
if ! XCODE_SCHEME="$SCHEME" "$SIM" dev build "$SRC" $BUILD_SETTINGS 2>&1 | tee "$OUT/build.log"; then
  echo "BUILD FAILED after $(( $(date +%s) - start )) s; see $OUT/build.log" >&2
  exit 1
fi
APP="$(grep -E '\.app$' "$OUT/build.log" | tail -1)"
echo "built in $(( $(date +%s) - start )) s: $APP"
[ -d "$APP" ] || { echo "no .app found in the build log" >&2; exit 1; }

step "Simulator device $PHONE ($MODEL)"
"$SIM" device path "$PHONE" >/dev/null 2>&1 || "$SIM" device create --model "$MODEL" "$PHONE"
# The simulator commands act on the device named by A64_DEVICE (its folder).
export A64_DEVICE="$("$SIM" device path "$PHONE")"
"$SIM" start "$PHONE" --wait 1200 || true
# `start` can return while the phone is still booting; the first boot draws on the CPU and is slow.
"$SIM" wait home 1800

step "Install and launch"
"$SIM" install "$APP"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")"
"$SIM" launch "$BUNDLE_ID"
"$SIM" wait app 300 || true
sleep 10
"$SIM" screenshot "$OUT/loop-running.png"
"$SIM" logs "$BUNDLE_ID" --lines 80 > "$OUT/app.log" 2>&1 || true
echo "screenshot: $OUT/loop-running.png"
