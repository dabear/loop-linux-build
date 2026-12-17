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
# Never signs in to Apple: with no Xcode here or on the server it stops and names the one-off command.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HOST="${1:?usage: $0 user@server}"
SSH="${SSH:-ssh}"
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

step "Build in Docker on the server (build-in-docker.sh; setup is skipped where already done)"
status=0
remote "cd ~/loop-linux-build && LOOP_BRANCH=$(printf %q "$LOOP_BRANCH") LOOP_WORKSPACE=$(printf %q "$LOOP_WORKSPACE") BUILD_ONLY=1 \
XCODE_SRC=$xcode_src ./build-in-docker.sh" || status=$?

step "Download the results (also after a failure: the logs)"
mkdir -p "$HERE/out"
# Remove the previous run's results first, so a failed run cannot leave an old Loop.app.tar.gz looking current.
rm -f "$HERE/out/Loop.app.tar.gz" "$HERE/out/apple-sim-screenshot.png" "$HERE/out/build.log" "$HERE/out/container.log" \
  "$HERE/out/revision.txt" "$HERE/out/app.log" "$HERE/out/loop-running.png"
if ! rsync -a -e "$SSH" "$HOST:loop-linux-build/out/" "$HERE/out/"; then
  echo "could not download the results" >&2
  [ "$status" != 0 ] || status=1
fi
ls -lh "$HERE/out"
if [ "$status" != 0 ]; then
  echo "error: the build on the server failed (exit $status); see out/container.log and out/build.log" >&2
  exit "$status"
fi

[ "${NO_SIM:-0}" = 1 ] && exit 0
step "Run it in Apple's Simulator on this Mac"
"$HERE/run-in-apple-simulator.sh" "$HERE/out/Loop.app.tar.gz"
