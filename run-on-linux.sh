#!/usr/bin/env bash
# On a Linux computer: set up (once) and build Loop, unattended.
#
#   XCODE_SRC   Xcode.app or Xcode.xip for the iOS SDK. If unset, the usual places are searched:
#               ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.app, ~/Xcode*.app, /opt/Xcode*.app
#   XCODE_FROM  user@mac: copy /Applications/Xcode*.app from that Mac over SSH when no Xcode is found here
#   BUILD_ONLY  1: only build (no simulator); see build-loop.sh for the other settings
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

find_xcode() {
  local c
  for c in "$HOME"/Downloads/Xcode*.xip "$HOME"/xcode/Xcode*.app "$HOME"/Xcode*.app /opt/Xcode*.app; do
    [ -e "$c" ] && { echo "$c"; return 0; }
  done
  return 1
}

if [ -z "${XCODE_SRC:-}" ]; then
  if XCODE_SRC="$(find_xcode)"; then
    echo "== Xcode: found $XCODE_SRC"
  elif [ -n "${XCODE_FROM:-}" ]; then
    app="$(ssh "$XCODE_FROM" 'ls -d /Applications/Xcode*.app | head -1')"
    echo "== Xcode: copying $app from $XCODE_FROM (about 10 GB, once)"
    mkdir -p "$HOME/xcode"
    rsync -a "$XCODE_FROM:$app" "$HOME/xcode/"
    XCODE_SRC="$HOME/xcode/$(basename "$app")"
  else
    echo "== Xcode: none found. Downloading it needs an Apple ID sign-in (the only interactive step)."
    echo "   To avoid it: put Xcode.xip in ~/Downloads, or set XCODE_FROM=user@mac to copy it from a Mac."
    "$HOME/sim/squashfs-root/AppRun" account download-xcode 2>/dev/null || true
    XCODE_SRC="$(find_xcode)" || { echo "no Xcode available; see README, What you need" >&2; exit 1; }
  fi
fi
export XCODE_SRC

"$HERE/setup-linux.sh"
"$HERE/build-loop.sh"
