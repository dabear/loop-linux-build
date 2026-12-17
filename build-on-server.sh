#!/usr/bin/env bash
# On a Mac: build Loop on a Linux server in Docker, bring the app back, and run it in Apple's Simulator here.
# The server needs only Docker and SSH; the simulator runs on the Mac, not on the server.
#
#   usage: ./build-on-server.sh user@server
#   SSH        ssh command to use (default "ssh"; e.g. "ssh -S ~/.ssh/server.sock" to reuse an open connection)
#   XCODE_APP  Xcode to copy to the server for its iOS SDK (default: the first /Applications/Xcode*.app). Without one,
#              an Xcode*.xip in the server's ~/xcode is used (from the one-off get-xcode.sh there; the app is then
#              not run here, since Apple's Simulator needs Xcode on this Mac)
#   LOOP_BRANCH   LoopWorkspace branch or tag (default dev)
#   NO_SIM=1   stop after downloading the app
#   LOOP_TESTS, SKIP_LOOP_TESTS, LOOP_TEST_TARGETS  passed on to the build (README, "Loop's unit tests")
# Refuses to run when signing files are in this folder, which is copied to the server.
#   BUILD_TARGET=device  a signed out/Loop.ipa for real iPhones (DEVICE_BUILD_ACK=1, SIGNING_DIR, TEAM_ID: README,
#              "Signed builds for a real iPhone"). SIGNING_DIR is copied to the server's ~/.loop-linux-signing (0700)
#              for the run only and deleted afterwards, also when the build fails.
# Never signs in to Apple: with no Xcode here or on the server it stops and names the one-off command.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HOST="${1:?usage: $0 user@server}"
SSH="${SSH:-ssh}"
BUILD_TARGET="${BUILD_TARGET:-simulator}"
RESULT=Loop.app.tar.gz
device_env=""
. "$HERE/safety.sh"
case "$BUILD_TARGET" in
  simulator) safety_notice ;;
  device)
    . "$HERE/device-build.sh"
    device_check_ack || exit 1
    device_warning start
    device_check_inputs "$HERE" || exit 1
    RESULT=Loop.ipa
    NO_SIM=1   # a device build has no simulator app to run
    # TEAM_ID and the bundle ID are not secret (they are in every signed app); the files go over rsync, below
    device_env="BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR=\"\$HOME/.loop-linux-signing\" TEAM_ID=$(printf %q "$TEAM_ID") MAIN_APP_BUNDLE_IDENTIFIER=$(printf %q "$MAIN_APP_BUNDLE_IDENTIFIER") " ;;
  *) echo "error: BUILD_TARGET must be simulator or device (got \"$BUILD_TARGET\")" >&2; exit 1 ;;
esac
if [ -z "${XCODE_APP:-}" ]; then
  for XCODE_APP in /Applications/Xcode*.app; do [ -d "$XCODE_APP" ] && break; done
elif [ ! -d "$XCODE_APP" ]; then
  echo "XCODE_APP=$XCODE_APP does not exist" >&2; exit 1
fi
XCODE_APP="${XCODE_APP%/}"   # with a trailing slash rsync would copy the contents, not the app folder
LOOP_BRANCH="${LOOP_BRANCH:-${LOOP_REF:-dev}}"
LOOP_WORKSPACE="${LOOP_WORKSPACE:-${LOOP_REPO:-https://github.com/LoopKit/LoopWorkspace.git}}"
XCODE_NAME="$(basename "$XCODE_APP")"
step() { printf '\n== %s\n' "$*"; }
# shellcheck disable=SC2086 # SSH may hold options ("ssh -S socket"), so it is split into words on purpose
remote() { $SSH "$HOST" "$@"; }

# This folder is copied to the server: no signing files may be in it (SIGNING_DIR is copied separately, below)
check_no_signing_files "$HERE" || exit 1
# Passed on to the build on the server: Loop's tests, and that the safety note is printed here
tests_env=""
for v in LOOP_TESTS SKIP_LOOP_TESTS LOOP_TEST_TARGETS; do
  [ -z "${!v:-}" ] || tests_env="$tests_env$v=$(printf %q "${!v}") "
done

step "Server"
remote 'uname -m; docker version --format "docker {{.Server.Version}}"'

if [ -d "$XCODE_APP" ]; then
  step "Copy the scripts and $XCODE_NAME to the server (Xcode: about 10 GB once, then only changes)"
  rsync -a --delete --exclude .git --exclude out -e "$SSH" "$HERE/" "$HOST:loop-linux-build/"
  rsync -a -e "$SSH" "$XCODE_APP" "$HOST:xcode/"
  xcode_src="\"\$HOME/xcode/\"$(printf %q "$XCODE_NAME")"
else
  step "No Xcode in /Applications here: looking for an Xcode*.xip in the server's ~/xcode"
  rsync -a --delete --exclude .git --exclude out -e "$SSH" "$HERE/" "$HOST:loop-linux-build/"   # small: the scripts
  # shellcheck disable=SC2016 # expanded on the server
  xip="$(remote 'for f in ~/xcode/Xcode*.xip; do [ -f "$f" ] && { basename "$f"; break; }; done' </dev/null)" || xip=""
  if [ -z "$xip" ]; then
    echo "error: no Xcode on this Mac (/Applications/Xcode*.app) and no Xcode*.xip in ~/xcode on $HOST.
  This script never signs in to Apple. Either install Xcode on this Mac, or download Xcode.xip once on the server
  with your Apple ID (read about Apple's terms first: README, \"Get Xcode from Apple\"):
    $SSH -t $HOST 'cd loop-linux-build && APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh --docker'
  Then run this again." >&2
    exit 1
  fi
  echo "   using ~/xcode/$xip on the server"
  xcode_src="\"\$HOME/xcode/\"$(printf %q "$xip")"
  if [ "${NO_SIM:-0}" != 1 ]; then
    echo "   (no Xcode on this Mac, so the app is only downloaded, not run in Apple's Simulator)"
    NO_SIM=1
  fi
fi

if [ "$BUILD_TARGET" = device ]; then
  step "Copy the signing files to the server's ~/.loop-linux-signing (0700; deleted at the end)"
  trap 'remote "rm -rf ~/.loop-linux-signing" </dev/null \
    || echo "warning: could not delete ~/.loop-linux-signing on $HOST: delete it yourself" >&2' EXIT
  remote 'rm -rf ~/.loop-linux-signing && mkdir -m 700 ~/.loop-linux-signing' </dev/null
  rsync -a --chmod=D700,F600 -e "$SSH" "$(cd "$SIGNING_DIR" && pwd -P)/" "$HOST:.loop-linux-signing/"
fi

step "Build in Docker on the server (build-in-docker.sh; setup is skipped where already done)"
status=0
remote "cd ~/loop-linux-build && ${device_env}${tests_env}SAFETY_NOTICE_SHOWN=1 LOOP_BRANCH=$(printf %q "$LOOP_BRANCH") LOOP_WORKSPACE=$(printf %q "$LOOP_WORKSPACE") BUILD_ONLY=1 \
XCODE_SRC=$xcode_src ./build-in-docker.sh" || status=$?

step "Download the results (also after a failure: the logs)"
mkdir -p "$HERE/out"
# Remove the previous run's results first, so a failed run cannot leave an old Loop.app.tar.gz looking current.
rm -f "$HERE/out/Loop.app.tar.gz" "$HERE/out/Loop.ipa" "$HERE/out/apple-sim-screenshot.png" "$HERE/out/build.log" \
  "$HERE/out/container.log" "$HERE/out/revision.txt" "$HERE/out/app.log" "$HERE/out/loop-running.png" \
  "$HERE/out/SAFETY-NOTICE.txt" "$HERE/out/loop-tests.txt" "$HERE/out/test.log"
if ! rsync -a -e "$SSH" "$HOST:loop-linux-build/out/" "$HERE/out/"; then
  echo "could not download the results" >&2
  [ "$status" != 0 ] || status=1
fi
ls -lh "$HERE/out"
if [ "$status" != 0 ]; then
  echo "error: the build on the server failed (exit $status); see out/container.log and out/build.log" >&2
  exit "$status"
fi
if [ "$BUILD_TARGET" = device ]; then
  [ -s "$HERE/out/$RESULT" ] || { echo "error: no out/$RESULT came back; see out/container.log" >&2; exit 1; }
  echo "Done: $HERE/out/$RESULT"
  device_warning end
fi

if [ "${NO_SIM:-0}" != 1 ]; then
  step "Run it in Apple's Simulator on this Mac"
  SAFETY_NOTICE_SHOWN=1 "$HERE/run-in-apple-simulator.sh" "$HERE/out/Loop.app.tar.gz"
fi
[ "$BUILD_TARGET" = device ] || safety_notice
