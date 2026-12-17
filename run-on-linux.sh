#!/usr/bin/env bash
# On a Linux computer: set up (once) and build Loop, unattended.
#
#   XCODE_SRC   Xcode.app or Xcode.xip for the iOS SDK. If unset, the usual places are searched:
#               ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.xip, ~/xcode/Xcode*.app, ~/Xcode*.app, /opt/Xcode*.app
#   XCODE_FROM  user@mac: copy /Applications/Xcode*.app from that Mac over SSH when no Xcode is found here
#   BUILD_ONLY  1: only build (no simulator); see build-loop.sh for the other settings
#   BUILD_TARGET=device  a signed Loop.ipa for real iPhones (DEVICE_BUILD_ACK=1, SIGNING_DIR, TEAM_ID: device-build.sh)
# Never signs in to Apple: without Xcode it stops and names the one-off ./get-xcode.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "error: $*" >&2; exit 1; }

# A device build: the opt-in and the signing inputs are checked before the long setup (build-loop.sh checks them again).
# In Docker build-in-docker.sh has checked them on the host; the mounted files may not be readable here yet.
if [ "${BUILD_TARGET:-simulator}" = device ]; then
  . "$HERE/device-build.sh"
  device_check_ack || exit 1
  [ -e /.dockerenv ] || device_check_inputs "$HERE" >/dev/null || exit 1
  export BUILD_ONLY=1   # no simulator, so the setup skips the iOS runtime
fi

. "$HERE/find-xcode.sh"
if [ -e /.dockerenv ]; then preflight "$HOME" 60; else preflight "$HOME" 80; fi
resolve_xcode || die "$(no_xcode_help)"
export XCODE_SRC

# Administrator rights: setup-linux.sh installs packages with sudo (not needed in the Docker image: passwordless).
if [ "$(id -u)" != 0 ] && ! sudo -n true 2>/dev/null; then
  command -v sudo >/dev/null || die "sudo is not installed; the setup needs it to install packages"
  ( : </dev/tty ) 2>/dev/null || die "sudo needs a password but there is no terminal to type it in.
  Run this in a terminal, or use Docker (README, Option D)."
  echo "== The setup installs system packages: sudo may ask for your password."
fi

"$HERE/setup-linux.sh"
"$HERE/build-loop.sh"
