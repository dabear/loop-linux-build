#!/usr/bin/env bash
# Build Loop on Linux for the iOS simulator and run it in Apple's simulator runtime (x86Sim / Arm64Sim).
# Run setup-linux.sh once first. Rerunnable: it updates the checkout and rebuilds.
#
#   LOOP_WORKSPACE  git URL of LoopWorkspace (default LoopKit's)
#   LOOP_COMMIT  optional exact commit of the workspace to build (default: the branch's latest)
#   LOOP_BRANCH   branch or tag to build (default dev)
#   SRC        checkout folder (default ~/src/LoopWorkspace)
#   SCHEME     Xcode scheme (default LoopWorkspace)
#   PHONE      simulator device name (default loop), MODEL its model (default "iPhone 17 Pro")
#   OUT        where logs and the screenshot go (default ~/loop-build-out)
#   BUILD_ONLY=1  stop after the build: pack Loop.app as $OUT/Loop.app.tar.gz, no simulator
#   BUILD_TARGET  simulator (default) or device: a Release build for real iPhones, signed into $OUT/Loop.ipa by
#              sign-loop.sh; needs DEVICE_BUILD_ACK=1, SIGNING_DIR and TEAM_ID (device-build.sh, README "Signed builds
#              for a real iPhone"). No simulator is used.
set -euo pipefail
# The compiler's module cache opens many files at once; a soft limit of 1024 (common in containers) is too low.
ulimit -n "$(ulimit -Hn)" 2>/dev/null || true
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD_TARGET="${BUILD_TARGET:-simulator}"
case "$BUILD_TARGET" in
  simulator) ;;
  device)
    . "$HERE/device-build.sh"
    device_check_ack || exit 1
    device_warning start
    export DEVICE_WARNED=1   # sign-loop.sh: printed here, at the start and the end
    SIGN_TMP="$(mktemp -d "${TMPDIR:-/tmp}/loop-signing.XXXXXX")"
    trap 'rm -rf "$SIGN_TMP"' EXIT
    device_readable_copy "$SIGN_TMP/signing" || exit 1
    device_check_inputs "$HERE" || exit 1 ;;
  *) echo "error: BUILD_TARGET must be simulator or device (got \"$BUILD_TARGET\")" >&2; exit 1 ;;
esac

# LOOP_REPO / LOOP_REF: the old names, still accepted.
LOOP_WORKSPACE="${LOOP_WORKSPACE:-${LOOP_REPO:-https://github.com/LoopKit/LoopWorkspace.git}}"
LOOP_BRANCH="${LOOP_BRANCH:-${LOOP_REF:-dev}}"
SRC="${SRC:-$HOME/src/LoopWorkspace}"
SCHEME="${SCHEME:-LoopWorkspace}"
PHONE="${PHONE:-loop}"
MODEL="${MODEL:-iPhone 17 Pro}"
OUT="${OUT:-$HOME/loop-build-out}"
# Build settings passed to the build; defaults match Loop's own minimums (docs/BLOCKERS.md #13).
# MAIN_APP_BUNDLE_IDENTIFIER: Loop builds it from your Apple team ID, empty here (it would give "com..loopkit").
if [ "$BUILD_TARGET" = simulator ]; then
  BUILD_SETTINGS="${BUILD_SETTINGS:-IPHONEOS_DEPLOYMENT_TARGET=17.6 WATCHOS_DEPLOYMENT_TARGET=10.6 MAIN_APP_BUNDLE_IDENTIFIER=com.linuxbuild.loopkit}"
else
  # A device build: bundle IDs, app group and team from your signing inputs, as LoopConfigOverride.xcconfig sets them
  BUILD_SETTINGS="${BUILD_SETTINGS:-IPHONEOS_DEPLOYMENT_TARGET=17.6 WATCHOS_DEPLOYMENT_TARGET=10.6}"
  BUILD_SETTINGS="$BUILD_SETTINGS MAIN_APP_BUNDLE_IDENTIFIER=$MAIN_APP_BUNDLE_IDENTIFIER DEVELOPMENT_TEAM=$TEAM_ID LOOP_DEVELOPMENT_TEAM=$TEAM_ID"
fi
SIM="${SIM:-${SIM_DIR:-$HOME/sim}/squashfs-root/AppRun}"
[ -f "$HOME/.loop-linux-env" ] && [ -x "$SIM" ] || { echo "the setup is not done yet: run setup-linux.sh first" >&2; exit 1; }
# shellcheck source=/dev/null # written by setup-linux.sh: Swift (on arm64) and the plutil stand-in
. "$HOME/.loop-linux-env"

# Device commands name the phone explicitly; otherwise they act on the default device.
phone() { "$SIM" --phone "$PHONE" "$@"; }
step() { printf '\n== %s\n' "$*"; }
mkdir -p "$OUT"

step "Source: $LOOP_WORKSPACE @ $LOOP_BRANCH"
if [ ! -d "$SRC/.git" ]; then
  git clone --branch "$LOOP_BRANCH" --recurse-submodules "$LOOP_WORKSPACE" "$SRC"
else
  # Fetch from LOOP_WORKSPACE itself, so a changed LOOP_WORKSPACE takes effect. --force: loop-fixes.sh and the build change
  # tracked files, which would otherwise make the update fail once Loop changes those files.
  if [ -n "$(git -C "$SRC" status --porcelain --ignore-submodules=none)" ]; then
    echo "   Replacing changed files in $SRC (normally the last run's fixes; to build your own changes, use LOOP_WORKSPACE)"
  fi
  git -C "$SRC" fetch --quiet "$LOOP_WORKSPACE" "$LOOP_BRANCH"
  git -C "$SRC" checkout --quiet --force --detach FETCH_HEAD
  git -C "$SRC" submodule update --init --recursive --force --quiet
fi
if [ -n "${LOOP_COMMIT:-}" ]; then
  # An exact commit of the workspace (for a reproducible rebuild); its submodules follow that commit.
  git -C "$SRC" fetch --quiet "$LOOP_WORKSPACE" "$LOOP_COMMIT" 2>/dev/null || git -C "$SRC" fetch --quiet "$LOOP_WORKSPACE"
  git -C "$SRC" checkout --quiet --force --detach "$LOOP_COMMIT" || { echo "error: LOOP_COMMIT $LOOP_COMMIT not found in $LOOP_WORKSPACE" >&2; exit 1; }
  git -C "$SRC" submodule update --init --recursive --force --quiet
fi
git -C "$SRC" log -1 --format='%h %s' | tee "$OUT/revision.txt"

step "Linux fixes to Loop's source"
"$(cd "$(dirname "$0")" && pwd)/loop-fixes.sh" "$SRC"

if [ "$BUILD_TARGET" = device ]; then
  step "Build (scheme $SCHEME, Release for real iPhones, unsigned: signed in the next step)"
  rm -f "$OUT/Loop.ipa" "$OUT/Loop.app.tar.gz"   # a result from an earlier run must not pass for this one's
  DERIVED="${DERIVED_DATA:-$HOME/.cache/loop-linux-build/DerivedData-device}"
  start=$(date +%s)
  # The call x86Sim's own device mode makes (docs/SIGNING-DESIGN.md, section 1): `x86sim dev build` has no device mode
  # for Xcode workspaces. Signing is off here; sign-loop.sh signs every bundle afterwards.
  # shellcheck disable=SC2086 # BUILD_SETTINGS is a list of KEY=VALUE words
  if ! (cd "$SRC" && "$SIM" tool xcodebuild -workspace LoopWorkspace.xcworkspace -scheme "$SCHEME" \
        -configuration Release -destination generic/platform=iOS -derivedDataPath "$DERIVED" \
        CODE_SIGNING_ALLOWED=NO $BUILD_SETTINGS build) 2>&1 | tee "$OUT/build.log"; then
    echo "BUILD FAILED after $(( $(date +%s) - start )) s; see $OUT/build.log" >&2
    exit 1
  fi
  # The stand-in xcodebuild names what it built in "product: <path>" lines; the scheme builds several products.
  APP="$(sed -n 's|^product: \(.*/Loop\.app\)$|\1|p' "$OUT/build.log" | tail -1)"
  [ -n "$APP" ] || APP="$DERIVED/Build/Products/Release-iphoneos/Loop.app"
  echo "built in $(( $(date +%s) - start )) s: $APP"
  [ -d "$APP" ] || { echo "error: no Loop.app found (looked for a product: line in $OUT/build.log, then $APP)" >&2; exit 1; }

  step "Sign and pack Loop.ipa"
  LOOP_DIR="$SRC/Loop" "$HERE/sign-loop.sh" "$APP" "$OUT/Loop.ipa"

  step "Outputs"
  ls -lh "$OUT"
  echo "The signed app: $OUT/Loop.ipa"
  device_warning end
  exit 0
fi

step "Build (scheme $SCHEME, simulator; the first build takes several minutes)"
rm -f "$OUT/Loop.app.tar.gz"   # a result from an earlier run must not pass for this one's
start=$(date +%s)
# shellcheck disable=SC2086 # BUILD_SETTINGS is a list of KEY=VALUE words
if ! XCODE_SCHEME="$SCHEME" "$SIM" dev build "$SRC" $BUILD_SETTINGS 2>&1 | tee "$OUT/build.log"; then
  echo "BUILD FAILED after $(( $(date +%s) - start )) s; see $OUT/build.log" >&2
  exit 1
fi
APP="$(grep -E '\.app$' "$OUT/build.log" | tail -1)" || APP=""   # no match must reach the message below
echo "built in $(( $(date +%s) - start )) s: $APP"
[ -n "$APP" ] && [ -d "$APP" ] || { echo "no .app found in the build log; see $OUT/build.log" >&2; exit 1; }

tar -czf "$OUT/Loop.app.tar.gz" -C "$(dirname "$APP")" "$(basename "$APP")"
if [ "${BUILD_ONLY:-0}" = 1 ]; then
  step "Outputs"
  ls -lh "$OUT"
  echo "The app: $OUT/Loop.app.tar.gz"
  echo "Run it in Apple's Simulator on a Mac: copy it there and run ./run-in-apple-simulator.sh Loop.app.tar.gz"
  exit 0
fi

step "Simulator device $PHONE ($MODEL)"
"$SIM" device path "$PHONE" >/dev/null 2>&1 || "$SIM" device create --model "$MODEL" "$PHONE"
"$SIM" start "$PHONE" --wait 1200 || true
# `start` can return while the phone is still booting; the first boot draws on the CPU and is slow.
phone wait home 1800

step "Install and launch"
phone install "$APP"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")"
phone launch "$BUNDLE_ID"
phone wait app 300 || true
sleep 10
phone screenshot "$OUT/loop-running.png"
phone logs "$BUNDLE_ID" --lines 80 > "$OUT/app.log" 2>&1 || true
echo "screenshot: $OUT/loop-running.png"
