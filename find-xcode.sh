# shellcheck shell=bash
# Sourced by run-on-linux.sh and build-in-docker.sh: sets XCODE_SRC to an Xcode.app or Xcode.xip, and offers a short
# preflight check.
# Order: XCODE_SRC if set; ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.xip (get-xcode.sh), ~/xcode/Xcode*.app,
# ~/Xcode*.app, /opt/Xcode*.app; with XCODE_FROM=user@mac, a copy of that Mac's /Applications/Xcode*.app (over SSH, once).
# Never signs in to Apple: without Xcode the callers stop with no_xcode_help, which names the one-off get-xcode.sh.
# Callers use these functions in `if` / `||`, where `set -e` is off: every step below returns on failure itself.
FIND_XCODE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

find_xcode() {
  local c
  for c in "$HOME"/Downloads/Xcode*.xip "$HOME"/xcode/Xcode*.xip "$HOME"/xcode/Xcode*.app "$HOME"/Xcode*.app /opt/Xcode*.app; do
    [ -e "$c" ] && { echo "$c"; return 0; }
  done
  return 1
}

# On GitHub Actions, also as an annotation, so the reason shows at the top of the run.
gha_error() { if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::error::$*" >&2; fi; }   # stderr: not captured by $(...)

# What to do when no Xcode is found: for die "$(no_xcode_help)"
no_xcode_help() {
  gha_error "No Xcode found for the iOS SDK. Run the workflow \"1 · Get Xcode (one time)\" or set XCODE_SRC / the XCODE_XIP_URL secret; see docs/GITHUB-ACTIONS.md."
  cat <<EOF
no Xcode found (looked in ~/Downloads/Xcode*.xip, ~/xcode/Xcode*.xip and *.app, ~/Xcode*.app, /opt/Xcode*.app).
  The build never signs in to Apple by itself. Get Xcode once, then run this again; any one of:
  - download it from Apple with your Apple ID, once (read about Apple's terms first: README, "Get Xcode from Apple"):
      cd $FIND_XCODE_DIR && APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh
    or, in this project's Docker container:
      cd $FIND_XCODE_DIR && APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh --docker
  - put Xcode.xip (https://developer.apple.com/download/all/?q=Xcode) in ~/Downloads or ~/xcode
  - set XCODE_SRC=/path/to/Xcode.xip, or XCODE_FROM=user@mac to copy Xcode from a Mac
EOF
}

resolve_xcode() {
  if [ -n "${XCODE_SRC:-}" ]; then
    [ -e "$XCODE_SRC" ] || { gha_error "XCODE_SRC=$XCODE_SRC does not exist"; echo "XCODE_SRC=$XCODE_SRC does not exist" >&2; return 1; }
    case "$XCODE_SRC" in /*) ;; *) XCODE_SRC="$PWD/$XCODE_SRC" ;; esac   # later steps change folder
    return 0
  fi
  if XCODE_SRC="$(find_xcode)"; then
    echo "== Xcode: found $XCODE_SRC"
  elif [ -n "${XCODE_FROM:-}" ]; then
    local app
    app="$(ssh "$XCODE_FROM" 'ls -d /Applications/Xcode*.app 2>/dev/null | head -1' </dev/null)" || app=""
    [ -n "$app" ] || { echo "could not find /Applications/Xcode*.app on $XCODE_FROM (is SSH working?)" >&2; return 1; }
    echo "== Xcode: copying $app from $XCODE_FROM (about 10 GB, once)"
    # Copy into .incoming and move it into place only when complete, so an interrupted copy is resumed, not used.
    mkdir -p "$HOME/xcode/.incoming" || return 1
    rsync -a "$XCODE_FROM:$app" "$HOME/xcode/.incoming/" </dev/null || { echo "copying Xcode failed; run again to resume" >&2; return 1; }
    mv "$HOME/xcode/.incoming/$(basename "$app")" "$HOME/xcode/" || return 1
    XCODE_SRC="$HOME/xcode/$(basename "$app")"
  else
    return 1
  fi
}

# preflight PATH NEED_GB: CPU type (stops), memory and free disk space on PATH (warns). Before the long downloads.
preflight() {
  local arch free_gb mem_gb
  arch="$(uname -m)"
  case "$arch" in
    x86_64|aarch64) echo "== Preflight: CPU $arch" ;;
    *) echo "This computer's CPU type ($arch) is not supported: x86-64 or arm64 only." >&2; return 1 ;;
  esac
  mem_gb="$(awk '/^MemTotal:/ {print int($2 / 1048576)}' /proc/meminfo 2>/dev/null)" || mem_gb=""
  if [ -n "$mem_gb" ] && [ "$mem_gb" -lt 7 ]; then
    echo "!! Only about $mem_gb GB of memory; 8 GB is the minimum and 16 GB recommended. The build may fail or be slow."
  fi
  free_gb="$(df -Pk "$1" 2>/dev/null | awk 'NR==2 {print int($4 / 1048576)}')" || free_gb=""
  if [ -n "$free_gb" ] && [ "$free_gb" -lt "$2" ]; then
    echo "!! Only $free_gb GB free on $1; this needs about $2 GB. Free up space first, or the build may stop part-way."
  elif [ -n "$free_gb" ]; then
    echo "== Preflight: $free_gb GB free on $1 (about $2 GB needed)"
  fi
  return 0
}
