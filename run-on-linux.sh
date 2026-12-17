#!/usr/bin/env bash
# On a Linux computer: set up (once) and build Loop, unattended.
#
#   XCODE_SRC   Xcode.app or Xcode.xip for the iOS SDK. If unset, the usual places are searched:
#               ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.xip, ~/xcode/Xcode*.app, ~/Xcode*.app, /opt/Xcode*.app
#   XCODE_FROM  user@mac: copy /Applications/Xcode*.app from that Mac over SSH when no Xcode is found here
#   BUILD_ONLY  1: only build (no simulator); see build-loop.sh for the other settings
# Never signs in to Apple: without Xcode it stops and names the one-off ./get-xcode.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "error: $*" >&2; exit 1; }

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
