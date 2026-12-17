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
#   LOOP_TESTS=1  also run Loop's unit tests (LOOP_TEST_TARGETS, default "LoopTests LoopKitTests") in a simulated
#              iPhone; failing tests fail the run (a device build stops before it is built). Needs the iOS runtime,
#              which setup-linux.sh then installs also with BUILD_ONLY=1. Off by default (README, "Loop's unit tests").
#   SKIP_LOOP_TESTS=1  never run them, also when LOOP_TESTS=1; said so in the output and out/loop-tests.txt
#   CI_RUN_URL  link to the CI run, recorded in the app's build details (on GitHub Actions: found by itself)
set -euo pipefail
# The compiler's module cache opens many files at once; a soft limit of 1024 (common in containers) is too low.
ulimit -n "$(ulimit -Hn)" 2>/dev/null || true
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/safety.sh"
BUILD_TARGET="${BUILD_TARGET:-simulator}"
case "$BUILD_TARGET" in
  simulator) safety_notice ;;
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

# Loop's unit tests. The gate for device builds: with LOOP_TESTS=1 they must pass before a device build is made.
# DEVICE_TESTS_DEFAULT is 0 (the gate is off unless asked for) because x86Sim runs tests only in a simulated phone,
# which the default build-only container does not have, and Loop's tests have not been run with x86Sim yet. Set it to
# 1 once they have.
DEVICE_TESTS_DEFAULT=0
if [ "$BUILD_TARGET" = device ]; then LOOP_TESTS="${LOOP_TESTS:-$DEVICE_TESTS_DEFAULT}"; else LOOP_TESTS="${LOOP_TESTS:-0}"; fi
if [ "${SKIP_LOOP_TESTS:-0}" = 1 ]; then TESTS=skip
elif [ "$LOOP_TESTS" = 1 ]; then TESTS=run
else TESTS=off
fi
LOOP_TEST_TARGETS="${LOOP_TEST_TARGETS:-LoopTests LoopKitTests}"

# Build settings passed to the build; defaults match Loop's own minimums (docs/BLOCKERS.md #13).
# MAIN_APP_BUNDLE_IDENTIFIER: Loop builds it from your Apple team ID, empty here (it would give "com..loopkit").
SIM_SETTINGS="IPHONEOS_DEPLOYMENT_TARGET=17.6 WATCHOS_DEPLOYMENT_TARGET=10.6 MAIN_APP_BUNDLE_IDENTIFIER=com.linuxbuild.loopkit"
if [ "$BUILD_TARGET" = simulator ]; then
  BUILD_SETTINGS="${BUILD_SETTINGS:-$SIM_SETTINGS}"
  TEST_SETTINGS="$BUILD_SETTINGS"
else
  # A device build: the team from your signing inputs. MAIN_APP_BUNDLE_IDENTIFIER goes into LoopConfigOverride.xcconfig
  # instead (set_device_identifiers), as in LoopKit's browser build: on the command line it would replace the
  # "$(inherited).Loop" Loop's project adds, and the bundle IDs and app group would not be the browser build's.
  BUILD_SETTINGS="${BUILD_SETTINGS:-IPHONEOS_DEPLOYMENT_TARGET=17.6 WATCHOS_DEPLOYMENT_TARGET=10.6}"
  BUILD_SETTINGS="$BUILD_SETTINGS DEVELOPMENT_TEAM=$TEAM_ID LOOP_DEVELOPMENT_TEAM=$TEAM_ID"
  TEST_SETTINGS="$SIM_SETTINGS"   # the tests run in the simulator, unsigned
fi
SIM="${SIM:-${SIM_DIR:-$HOME/sim}/squashfs-root/AppRun}"
[ -f "$HOME/.loop-linux-env" ] && [ -x "$SIM" ] || { echo "the setup is not done yet: run setup-linux.sh first" >&2; exit 1; }
# shellcheck source=/dev/null # written by setup-linux.sh: Swift (on arm64) and the plutil stand-in
. "$HOME/.loop-linux-env"

# Device commands name the phone explicitly; otherwise they act on the default device.
phone() { "$SIM" --phone "$PHONE" "$@"; }
step() { printf '\n== %s\n' "$*"; }
mkdir -p "$OUT"
rm -f "$OUT/loop-tests.txt" "$OUT/test.log"
safety_file "$OUT" "$BUILD_TARGET"

# The phone: created the first time, started, and waited for (the first boot draws on the CPU and is slow)
boot_phone() {
  step "Simulator device $PHONE ($MODEL)"
  "$SIM" device path "$PHONE" >/dev/null 2>&1 || "$SIM" device create --model "$MODEL" "$PHONE" || return 1
  "$SIM" start "$PHONE" --wait 1200 || true
  # `start` can return while the phone is still booting
  phone wait home 1800
}

# Loop's unit tests in the simulated phone, through x86Sim's xcodebuild (as `xcodebuild test` in Apple's simulator).
# The result goes to $OUT/loop-tests.txt, the log to $OUT/test.log.
run_loop_tests() {
  local t only=() start rc=0
  for t in $LOOP_TEST_TARGETS; do only+=("-only-testing:$t"); done
  if ! boot_phone; then
    echo "FAILED: no simulated phone to run them in (the iOS runtime is installed by setup-linux.sh with LOOP_TESTS=1)" >"$OUT/loop-tests.txt"
    echo "error: Loop's tests need a simulated iPhone, and it did not start; see the lines above" >&2
    return 1
  fi
  step "Loop's unit tests ($LOOP_TEST_TARGETS), in the simulated phone; the log goes to $OUT/test.log"
  start=$(date +%s)
  # shellcheck disable=SC2086 # TEST_SETTINGS is a list of KEY=VALUE words
  (cd "$SRC" && "$SIM" tool xcodebuild test -workspace LoopWorkspace.xcworkspace -scheme "$SCHEME" \
     -destination "platform=iOS Simulator,name=$PHONE" \
     -derivedDataPath "${TEST_DERIVED_DATA:-$HOME/.cache/loop-linux-build/DerivedData-tests}" \
     "${only[@]}" $TEST_SETTINGS) >"$OUT/test.log" 2>&1 || rc=$?
  grep -E 'Executed [0-9]+ tests?|TEST (SUCCEEDED|FAILED)|Test Suite .* (passed|failed)' "$OUT/test.log" | tail -n 4 || true
  if [ "$rc" = 0 ]; then
    echo "passed ($LOOP_TEST_TARGETS) in $(( $(date +%s) - start )) s" >"$OUT/loop-tests.txt"
    echo "Loop's tests passed"
  else
    echo "FAILED ($LOOP_TEST_TARGETS, exit $rc); see test.log" >"$OUT/loop-tests.txt"
    tail -n 25 "$OUT/test.log" >&2 || true
    echo "error: Loop's tests failed (exit $rc); see $OUT/test.log" >&2
    return 1
  fi
}

# A device build's identifiers, where LoopWorkspace sets them (its LoopConfigOverride.xcconfig, included last by
# Loop.xcconfig): MAIN_APP_BUNDLE_IDENTIFIER (default com.$TEAM_ID.loopkit). Loop's project adds ".Loop", so the app is
# com.TEAMID.loopkit.Loop, its extensions below it and the app group group.com.TEAMID.loopkit.LoopGroup: the identifiers
# LoopKit's browser build registers (LoopWorkspace fastlane/Fastfile) and LoopDocs has you set up. Rewritten each run.
set_device_identifiers() {
  local f="$SRC/LoopConfigOverride.xcconfig" begin="// >>> loop-linux-build device build" end="// <<< loop-linux-build"
  [ -f "$f" ] || : >"$f"
  awk -v b="$begin" -v e="$end" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  printf '%s\nMAIN_APP_BUNDLE_IDENTIFIER = %s\n%s\n' "$begin" "$MAIN_APP_BUNDLE_IDENTIFIER" "$end" >>"$f"
  echo "   MAIN_APP_BUNDLE_IDENTIFIER = $MAIN_APP_BUNDLE_IDENTIFIER in LoopConfigOverride.xcconfig (Loop adds .Loop: the app is $MAIN_APP_BUNDLE_IDENTIFIER.Loop)"
}

# When the tests are not run: why, in loop-tests.txt and the output
note_tests_not_run() {
  if [ "$TESTS" = skip ]; then
    echo "SKIPPED: SKIP_LOOP_TESTS=1 was set, Loop's unit tests were not run" >"$OUT/loop-tests.txt"
  else
    echo "not run: off by default (LOOP_TESTS=1 runs them in a simulated iPhone; README, \"Loop's unit tests\")" >"$OUT/loop-tests.txt"
  fi
  echo "   Loop's unit tests: $(cat "$OUT/loop-tests.txt")"
}

# Build details recorded in the app (Loop's BuildDetails.plist, through the hook loop-fixes.sh adds to Loop's
# capture-build-details.sh): toolchain, source, date, CI run. Credentials in the URL are left out.
write_build_details() {
  local f="$SRC/.loop-linux-build-details" sim_name=x86Sim sim_ver swift_ver url run
  [ "$(uname -m)" = aarch64 ] && sim_name=Arm64Sim
  sim_ver="$(cat "${SIM_DIR:-$HOME/sim}/.version" 2>/dev/null)" || sim_ver=""
  swift_ver="$(swift --version 2>&1 | sed -n 's/.*Swift version \([^ ]*\).*/\1/p' | head -n 1)" || swift_ver=""
  url="$(printf '%s' "$LOOP_WORKSPACE" | sed -E 's#^([A-Za-z][A-Za-z0-9+.-]*://)[^/@]*@#\1#')"
  run="$(ci_run_url)"
  {
    echo "loop-linux-build-toolchain=$sim_name ${sim_ver:-(version unknown)}, Swift ${swift_ver:-(version unknown)}"
    echo "loop-linux-build-workspace-url=$url"
    echo "loop-linux-build-workspace-branch=$LOOP_BRANCH"
    echo "loop-linux-build-workspace-commit=$(git -C "$SRC" rev-parse HEAD)"
    echo "loop-linux-build-date=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    [ -z "$run" ] || echo "loop-linux-build-ci-run=$run"
    echo "com-loopkit-LoopWorkspace-git-branch=$LOOP_BRANCH"   # empty otherwise: the checkout is detached
  } >"$f"
  # Not a change to the checkout: hidden from git status
  mkdir -p "$SRC/.git/info"
  grep -qxF .loop-linux-build-details "$SRC/.git/info/exclude" 2>/dev/null \
    || echo .loop-linux-build-details >>"$SRC/.git/info/exclude"
  echo "   build details for the app: $(sed -n 's/^loop-linux-build-toolchain=//p' "$f")"
}

# The build details as they ended up in the built app, or a note when they are missing (never fails the build)
show_build_details() {
  python3 -I - "$1/BuildDetails.plist" <<'EOF' 2>/dev/null \
    || echo "   (no build details from this project in $1/BuildDetails.plist; the app itself is not affected)"
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
keys = [k for k in sorted(d) if k.startswith("loop-linux-build-")]
if not keys:
    sys.exit(1)
print("   Build details in the app (BuildDetails.plist):")
for k in keys:
    print(f"     {k} = {d[k]}")
EOF
}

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
[ -n "${LOOP_COMMIT:-}" ] || echo "   ($LOOP_BRANCH changes over time; the exact commit is in revision.txt and in the app's build details)"

step "Linux fixes to Loop's source"
"$HERE/loop-fixes.sh" "$SRC"
write_build_details

if [ "$BUILD_TARGET" = device ]; then
  # The gate: with LOOP_TESTS=1, Loop's tests must pass before the device build is made
  if [ "$TESTS" = run ]; then
    run_loop_tests || { echo "error: no device build was made, because Loop's tests did not pass (SKIP_LOOP_TESTS=1 skips them)" >&2; exit 1; }
  else
    note_tests_not_run
  fi
  step "Build (scheme $SCHEME, Release for real iPhones, unsigned: signed in the next step)"
  rm -f "$OUT/Loop.ipa" "$OUT/Loop.app.tar.gz" "$OUT/signing-summary.md"   # an earlier run's result must not pass for this one's
  set_device_identifiers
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
  show_build_details "$APP"

  step "Sign and pack Loop.ipa"
  LOOP_DIR="$SRC/Loop" "$HERE/sign-loop.sh" "$APP" "$OUT/Loop.ipa"

  step "Outputs"
  ls -lh "$OUT"
  echo "The signed app: $OUT/Loop.ipa"
  echo "Loop's unit tests: $(cat "$OUT/loop-tests.txt")"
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
show_build_details "$APP"

tar -czf "$OUT/Loop.app.tar.gz" -C "$(dirname "$APP")" "$(basename "$APP")"
if [ "$TESTS" = run ]; then
  run_loop_tests || { echo "error: the app is in $OUT/Loop.app.tar.gz, but Loop's tests failed" >&2; exit 1; }
else
  note_tests_not_run
fi
if [ "${BUILD_ONLY:-0}" = 1 ]; then
  step "Outputs"
  ls -lh "$OUT"
  echo "The app: $OUT/Loop.app.tar.gz"
  echo "Run it in Apple's Simulator on a Mac: copy it there and run ./run-in-apple-simulator.sh Loop.app.tar.gz"
  safety_notice
  exit 0
fi

if [ "$TESTS" != run ]; then boot_phone || exit 1; fi   # the tests have started it already

step "Install and launch"
phone install "$APP"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")"
phone launch "$BUNDLE_ID"
phone wait app 300 || true
sleep 10
phone screenshot "$OUT/loop-running.png"
phone logs "$BUNDLE_ID" --lines 80 > "$OUT/app.log" 2>&1 || true
echo "screenshot: $OUT/loop-running.png"
safety_notice
