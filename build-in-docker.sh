#!/usr/bin/env bash
# On a Linux computer with Docker: build Loop in a container, results in ./out. Nothing is installed on the host and
# no sudo is needed (your user must be able to run docker).
#
#   XCODE_SRC / XCODE_FROM  where the iOS SDK comes from; see find-xcode.sh (searched automatically)
#   LOOP_REF    LoopWorkspace branch or tag (default dev)
#   BUILD_ONLY  1 (default): build only, the app lands in out/Loop.app.tar.gz; 0: also run it in the simulator
#               in the container
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/find-xcode.sh"
resolve_xcode || { echo "no Xcode found: put Xcode.xip in ~/Downloads, or set XCODE_SRC or XCODE_FROM=user@mac" >&2; exit 1; }
XCODE_DIR="$(cd "$(dirname "$XCODE_SRC")" && pwd)"
XCODE_NAME="$(basename "$XCODE_SRC")"
step() { printf '\n== %s\n' "$*"; }

# --network host: Docker's bridge network can be far slower than the host's (seen behind a VPN).
step "Docker image"
docker build -q --network host -t loop-linux-build "$HERE" >/dev/null

step "Setup and build in the container (finished setup steps are kept in the volume loop-linux-home)"
docker rm -f loop-linux-build >/dev/null 2>&1 || true
# --privileged: the simulator tool uses user namespaces.
docker run -d --name loop-linux-build --privileged --network host \
  -v loop-linux-home:/home/builder -v "$XCODE_DIR:/xcode:ro" \
  -e XCODE_SRC="/xcode/$XCODE_NAME" -e LOOP_REF="${LOOP_REF:-dev}" -e BUILD_ONLY="${BUILD_ONLY:-1}" \
  loop-linux-build >/dev/null
docker logs -f loop-linux-build 2>&1 | grep --line-buffered -E '^== |^  fix:|BUILD (SUCCEEDED|FAILED)|built in|error:|FAIL' || true
status="$(docker wait loop-linux-build)"

step "Results in $HERE/out"
mkdir -p "$HERE/out"
docker cp loop-linux-build:/home/builder/loop-build-out/. "$HERE/out/" 2>/dev/null || true
ls -lh "$HERE/out"
[ "$status" = 0 ] || { echo "the container exited with $status; the full log: docker logs loop-linux-build (the build part is also in out/build.log)" >&2; exit "$status"; }
echo "Run it in Apple's Simulator on a Mac: ./run-in-apple-simulator.sh out/Loop.app.tar.gz"
