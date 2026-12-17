#!/usr/bin/env bash
# On a Linux computer: set up (once) and build Loop, unattended.
#
#   XCODE_SRC   Xcode.app or Xcode.xip for the iOS SDK. If unset, the usual places are searched:
#               ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.app, ~/Xcode*.app, /opt/Xcode*.app
#   XCODE_FROM  user@mac: copy /Applications/Xcode*.app from that Mac over SSH when no Xcode is found here
#   BUILD_ONLY  1: only build (no simulator); see build-loop.sh for the other settings
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "error: $*" >&2; exit 1; }

. "$HERE/find-xcode.sh"
if [ -e /.dockerenv ]; then preflight "$HOME" 60; else preflight "$HOME" 80; fi
if ! resolve_xcode; then
  # The simulator tool can download Xcode, but only after an Apple ID sign-in, so only when someone is at a terminal
  # and the tool is already installed (an earlier run). Otherwise say what to do instead of waiting for input.
  APPRUN="${SIM_DIR:-$HOME/sim}/squashfs-root/AppRun"
  [ -t 0 ] && [ -x "$APPRUN" ] || die "no Xcode found. Download Xcode.xip with a free Apple ID from
  https://developer.apple.com/download/all/?q=Xcode and put it in ~/Downloads, or set XCODE_SRC=/path/to/Xcode.xip,
  or XCODE_FROM=user@mac to copy it from a Mac. Then run this again."
  echo "== Xcode: none found. Downloading it with the simulator tool needs an Apple ID sign-in."
  "$APPRUN" account download-xcode || true
  XCODE_SRC="$(find_xcode)" || die "no Xcode available; see README, What you need"
fi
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
