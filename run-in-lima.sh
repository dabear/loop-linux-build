#!/usr/bin/env bash
# On a Mac: create (once) a Fedora Linux VM with Lima, then run setup-linux.sh and build-loop.sh inside it.
# The VM runs on the Mac, so Apple's SDK stays on an Apple-branded computer; that is our reading of Apple's license,
# not legal advice: read it and decide for yourself (README, "Licenses and Apple's terms").
#
#   VM         Lima instance name (default iossim)
#   VM_MEMORY  memory for a new VM in GB (default 20, less on a Mac with under 28 GB)
#   XCODE_APP  installed Xcode to take the SDK from (default: the first /Applications/Xcode*.app)
#   LOOP_BRANCH   LoopWorkspace branch or tag to build (default dev)
#   BUILD_ONLY    1 (default): build in the VM, then run the app in Apple's Simulator on this Mac; 0: also run the
#                 simulator inside the VM (does not finish booting on arm64 VMs yet)
#   NO_SIM        1: stop after copying the results to out/
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VM="${VM:-iossim}"
if [ -z "${XCODE_APP:-}" ]; then
  for XCODE_APP in /Applications/Xcode*.app; do [ -d "$XCODE_APP" ] && break; done
fi
[ -d "$XCODE_APP" ] || { echo "no Xcode found in /Applications: install Xcode, or set XCODE_APP" >&2; exit 1; }
LOOP_BRANCH="${LOOP_BRANCH:-${LOOP_REF:-dev}}"
LOOP_WORKSPACE="${LOOP_WORKSPACE:-${LOOP_REPO:-https://github.com/LoopKit/LoopWorkspace.git}}"
BUILD_ONLY="${BUILD_ONLY:-1}"
host_gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))
VM_MEMORY="${VM_MEMORY:-$(( host_gb >= 28 ? 20 : host_gb * 2 / 3 ))}"   # leave the Mac enough to keep working

if ! command -v limactl >/dev/null; then
  command -v brew >/dev/null || { echo "Lima is needed and is installed with Homebrew: install it from https://brew.sh first" >&2; exit 1; }
  brew install lima
fi
if ! grep -qx "$VM" <<<"$(limactl list -q)"; then
  echo "== Creating the VM $VM (8 CPUs, $VM_MEMORY GB memory, disk grows up to 250 GB)"
  limactl create --name="$VM" --vm-type=vz --cpus=8 --memory="$VM_MEMORY" --disk=250 \
    --mount="$XCODE_APP" --tty=false template:fedora
fi
grep -q Running <<<"$(limactl list "$VM" --format '{{.Status}}')" || limactl start --tty=false "$VM"

GUEST_HOME="$(limactl shell "$VM" -- bash -lc 'echo $HOME')"
GUEST_DIR="$GUEST_HOME/$(basename "$HERE")"   # limactl copy keeps this folder's name
limactl copy -r "$HERE" "$VM:$GUEST_HOME/"
status=0
limactl shell "$VM" -- bash -lc "cd $(printf %q "$GUEST_DIR") && BUILD_ONLY=$(printf %q "$BUILD_ONLY") XCODE_SRC=$(printf %q "$XCODE_APP") ./setup-linux.sh \
  && BUILD_ONLY=$(printf %q "$BUILD_ONLY") LOOP_BRANCH=$(printf %q "$LOOP_BRANCH") LOOP_WORKSPACE=$(printf %q "$LOOP_WORKSPACE") ./build-loop.sh" || status=$?

mkdir -p "$HERE/out"
# Remove the previous run's results first, so a failed run cannot leave an old Loop.app.tar.gz looking current.
rm -f "$HERE/out/Loop.app.tar.gz" "$HERE/out/apple-sim-screenshot.png" "$HERE/out/build.log" "$HERE/out/revision.txt" "$HERE/out/app.log"
limactl copy -r "$VM:$GUEST_HOME/loop-build-out/." "$HERE/out/" || [ "$status" != 0 ]
echo "results in $HERE/out"
[ "$status" = 0 ] || { echo "error: the setup or build in the VM failed (exit $status); see out/build.log" >&2; exit "$status"; }

if [ "$BUILD_ONLY" = 1 ] && [ "${NO_SIM:-0}" != 1 ]; then
  echo "== Run it in Apple's Simulator on this Mac"
  "$HERE/run-in-apple-simulator.sh" "$HERE/out/Loop.app.tar.gz"
fi
