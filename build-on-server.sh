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
XCODE_APP="${XCODE_APP:-$(ls -d /Applications/Xcode*.app | head -1)}"
LOOP_REF="${LOOP_REF:-dev}"
XCODE_NAME="$(basename "$XCODE_APP")"
step() { printf '\n== %s\n' "$*"; }
remote() { $SSH "$HOST" "$@"; }

step "Server"
remote 'uname -m; docker version --format "docker {{.Server.Version}}"'

step "Copy the scripts and $XCODE_NAME to the server (Xcode: once, then only changes)"
rsync -a --delete --exclude .git --exclude out -e "$SSH" "$HERE/" "$HOST:loop-linux-build/"
rsync -a -e "$SSH" "$XCODE_APP" "$HOST:xcode/"

# --network host: Docker's bridge network can be far slower than the host's (seen behind a VPN: 0.2 vs 40 MB/s).
step "Build in Docker on the server (setup is skipped where already done)"
remote "cd ~/loop-linux-build && docker build -q --network host -t loop-linux-build . >/dev/null && \
  docker rm -f loop-linux-build >/dev/null 2>&1; \
  docker run -d --name loop-linux-build --privileged --network host \
    -v loop-linux-home:/home/builder -v \"\$HOME/xcode:/xcode:ro\" \
    -e XCODE_SRC=/xcode/$XCODE_NAME -e LOOP_REF=$LOOP_REF -e BUILD_ONLY=1 loop-linux-build >/dev/null && \
  docker logs -f loop-linux-build 2>&1 | grep --line-buffered -E '^== |BUILD (SUCCEEDED|FAILED)|built in|error:|FAIL'; \
  exit \$(docker wait loop-linux-build)"

step "Download the app"
mkdir -p "$HERE/out"
remote 'docker cp loop-linux-build:/home/builder/loop-build-out/. - ' | tar -x -C "$HERE/out"
ls -lh "$HERE/out"

[ "${NO_SIM:-0}" = 1 ] && exit 0
step "Run it in Apple's Simulator on this Mac"
"$HERE/run-in-apple-simulator.sh" "$HERE/out/Loop.app.tar.gz"
