#!/usr/bin/env bash
# On a Mac: create (once) a Fedora Linux VM with Lima, then run setup-linux.sh and build-loop.sh inside it.
# Keeping the VM on Apple hardware keeps Apple's SDK on an Apple-branded computer, as its license asks.
#
#   VM         Lima instance name (default iossim)
#   XCODE_APP  installed Xcode to take the SDK from (default: the first /Applications/Xcode*.app)
#   LOOP_REF   LoopWorkspace branch or tag to build (default dev)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VM="${VM:-iossim}"
XCODE_APP="${XCODE_APP:-$(ls -d /Applications/Xcode*.app | head -1)}"
LOOP_REF="${LOOP_REF:-dev}"

command -v limactl >/dev/null || brew install lima
if ! limactl list -q | grep -qx "$VM"; then
  limactl create --name="$VM" --vm-type=vz --cpus=8 --memory=20 --disk=250 \
    --mount="$XCODE_APP" --tty=false template:fedora
fi
limactl list "$VM" --format '{{.Status}}' | grep -q Running || limactl start "$VM"

GUEST_HOME="$(limactl shell "$VM" -- bash -lc 'echo $HOME')"
limactl copy -r "$HERE" "$VM:$GUEST_HOME/"
limactl shell "$VM" -- bash -lc "cd ~/loop-linux-build && XCODE_SRC='$XCODE_APP' ./setup-linux.sh"
limactl shell "$VM" -- bash -lc "cd ~/loop-linux-build && LOOP_REF='$LOOP_REF' ./build-loop.sh"

mkdir -p "$HERE/out"
limactl copy -r "$VM:$GUEST_HOME/loop-build-out/." "$HERE/out/"
echo "results in $HERE/out"
