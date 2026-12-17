# Sourced by run-on-linux.sh and build-in-docker.sh: sets XCODE_SRC to an Xcode.app or Xcode.xip.
# Order: XCODE_SRC if set; ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.app, ~/Xcode*.app, /opt/Xcode*.app;
# with XCODE_FROM=user@mac, a copy of that Mac's /Applications/Xcode*.app (over SSH, once).
find_xcode() {
  local c
  for c in "$HOME"/Downloads/Xcode*.xip "$HOME"/xcode/Xcode*.app "$HOME"/Xcode*.app /opt/Xcode*.app; do
    [ -e "$c" ] && { echo "$c"; return 0; }
  done
  return 1
}

resolve_xcode() {
  [ -n "${XCODE_SRC:-}" ] && return 0
  if XCODE_SRC="$(find_xcode)"; then
    echo "== Xcode: found $XCODE_SRC"
  elif [ -n "${XCODE_FROM:-}" ]; then
    local app
    app="$(ssh "$XCODE_FROM" 'ls -d /Applications/Xcode*.app | head -1')"
    echo "== Xcode: copying $app from $XCODE_FROM (about 10 GB, once)"
    mkdir -p "$HOME/xcode"
    rsync -a "$XCODE_FROM:$app" "$HOME/xcode/"
    XCODE_SRC="$HOME/xcode/$(basename "$app")"
  else
    return 1
  fi
}
