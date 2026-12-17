#!/usr/bin/env bash
# On a Mac: build Loop on a Linux server in Docker, bring the app back, and run it in Apple's Simulator here.
# The server needs only Docker and SSH; the simulator runs on the Mac, not on the server.
#
#   usage: ./build-on-server.sh user@server
#   SSH        ssh command to use (default "ssh"; e.g. "ssh -S ~/.ssh/server.sock" to reuse an open connection)
#   XCODE_APP  Xcode to copy to the server for its iOS SDK (default: the first /Applications/Xcode*.app)
#   LOOP_REF   LoopWorkspace branch or tag (default dev)
#   NO_SIM=1   stop after downloading the app
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HOST="${1:?usage: $0 user@server}"
SSH="${SSH:-ssh}"
if [ -z "${XCODE_APP:-}" ]; then
  for XCODE_APP in /Applications/Xcode*.app; do [ -d "$XCODE_APP" ] && break; done
fi
[ -d "$XCODE_APP" ] || { echo "no Xcode found in /Applications: install Xcode, or set XCODE_APP" >&2; exit 1; }
XCODE_APP="${XCODE_APP%/}"   # with a trailing slash rsync would copy the contents, not the app folder
LOOP_REF="${LOOP_REF:-dev}"
XCODE_NAME="$(basename "$XCODE_APP")"
step() { printf '\n== %s\n' "$*"; }
# shellcheck disable=SC2086 # SSH may hold options ("ssh -S socket"), so it is split into words on purpose
remote() { $SSH "$HOST" "$@"; }

step "Server"
remote 'uname -m; docker version --format "docker {{.Server.Version}}"'

step "Copy the scripts and $XCODE_NAME to the server (Xcode: about 10 GB once, then only changes)"
rsync -a --delete --exclude .git --exclude out -e "$SSH" "$HERE/" "$HOST:loop-linux-build/"
rsync -a -e "$SSH" "$XCODE_APP" "$HOST:xcode/"

step "Build in Docker on the server (build-in-docker.sh; setup is skipped where already done)"
status=0
remote "cd ~/loop-linux-build && LOOP_REF=$(printf %q "$LOOP_REF") BUILD_ONLY=1 \
XCODE_SRC=\"\$HOME/xcode/\"$(printf %q "$XCODE_NAME") ./build-in-docker.sh" || status=$?

step "Download the results (also after a failure: the logs)"
mkdir -p "$HERE/out"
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
