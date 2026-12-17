# shellcheck shell=bash
# Sourced by build-loop.sh, sign-loop.sh, build-in-docker.sh and build-on-server.sh: device builds (BUILD_TARGET=device),
# a signed Loop.ipa for real iPhones (README, "Signed builds for a real iPhone"; docs/SIGNING-DESIGN.md).
#
#   BUILD_TARGET=device         a device build (the default, simulator, is not affected by anything here)
#   DEVICE_BUILD_ACK=1          required: you have read the warning below
#   SIGNING_DIR                 cert.p12, cert.password (both 0600), profiles/*.mobileprovision
#   TEAM_ID                     your Apple team ID (10 characters)
#   MAIN_APP_BUNDLE_IDENTIFIER  default com.$TEAM_ID.loopkit (Loop's own default)
# The functions only check and print; none prints a secret. They return non-zero with the reason on standard error.

device_warning() {   # $1: start | end
  local when="${1:-start}"
  echo "!! ================================================================================================"
  if [ "$when" = start ]; then
    echo "!! DEVICE BUILD: this makes a signed Loop.ipa for a real iPhone."
  else
    echo "!! DEVICE BUILD finished. Before you use this Loop.ipa, read this again:"
  fi
  echo "!! Loop is an automated insulin dosing app. This build uses a toolchain that neither Apple nor LoopKit has"
  echo "!! validated: swift.org's Swift compiler with x86Sim's changes, Linux stand-ins for Xcode's tools (Swift Build"
  echo "!! behind x86Sim's xcodebuild, actool, ibtool, rcodesign). A wrong build can dose wrongly. Test it thoroughly"
  echo "!! (for example with a simulated pump and CGM) before you rely on it."
  echo "!! This is not medical advice. Talk to your care team about any change to your therapy."
  echo "!! ================================================================================================"
}

# The opt-in: only DEVICE_BUILD_ACK=1 counts.
device_check_ack() {
  [ "${DEVICE_BUILD_ACK:-0}" = 1 ] && return 0
  cat >&2 <<'EOF'
error: BUILD_TARGET=device needs DEVICE_BUILD_ACK=1.
  A device build makes a signed Loop.ipa that can dose insulin on a real iPhone, built with a toolchain neither Apple
  nor LoopKit has validated. Read README, "Signed builds for a real iPhone", then run again with DEVICE_BUILD_ACK=1.
EOF
  return 1
}

# A file's permission bits for group and others, as "------" when there are none (ls works the same on Linux and macOS)
# shellcheck disable=SC2012 # only the mode column is read
_device_private() { [ "$(ls -lnL "$1" | cut -c5-10)" = "------" ]; }

# In Docker, the mounted SIGNING_DIR may belong to another user ID than the container's user, who then cannot read it
# (0700 / 0600). Copy it with the image's passwordless sudo into $1 (an empty folder of this run, removed by the caller
# at exit) and point SIGNING_DIR there. Does nothing when SIGNING_DIR is readable or unset.
device_readable_copy() {
  local d="${SIGNING_DIR:-}" to="$1" f need=0
  [ -n "$d" ] && [ -d "$d" ] || return 0
  if [ -r "$d" ] && [ -x "$d" ]; then
    # missing files are device_check_inputs' business; only unreadable ones need the copy
    for f in "$d/cert.p12" "$d/cert.password" "$d/profiles"; do [ -e "$f" ] && [ ! -r "$f" ] && need=1; done
  else
    need=1
  fi
  [ "$need" = 1 ] || return 0
  if [ -e /.dockerenv ] && sudo -n true 2>/dev/null; then
    (umask 077 && mkdir -p "$to") || return 1
    sudo cp -R "$d/." "$to/" && sudo chown -R "$(id -u):$(id -g)" "$to" && chmod -R go-rwx "$to" || return 1
    SIGNING_DIR="$to"
    export SIGNING_DIR
  else
    echo "error: user $(id -un) cannot read the files in SIGNING_DIR=$d" >&2
    return 1
  fi
}

# The signing inputs: present, private, sane. $1 (optional): a folder SIGNING_DIR must not be inside (this project's,
# which goes into the Docker build context and to a build server). Sets and exports MAIN_APP_BUNDLE_IDENTIFIER.
device_check_inputs() {
  local d="${SIGNING_DIR:-}" f n=0 bad=0 inside="${1:-}"
  if [ -z "$d" ]; then
    echo "error: set SIGNING_DIR to the folder with cert.p12, cert.password and profiles/*.mobileprovision (README, \"Signed builds for a real iPhone\")" >&2
    return 1
  fi
  [ -d "$d" ] || { echo "error: SIGNING_DIR=$d is not a folder" >&2; return 1; }
  d="$(cd "$d" && pwd -P)" || return 1
  if [ -n "$inside" ]; then
    inside="$(cd "$inside" && pwd -P)" || return 1
    case "$d/" in "$inside/"*)
      echo "error: SIGNING_DIR=$d is inside this project's folder ($inside); move it outside (it would be sent to Docker and to build servers)" >&2
      return 1 ;;
    esac
  fi
  for f in cert.p12 cert.password; do
    if [ ! -f "$d/$f" ] || [ ! -s "$d/$f" ]; then
      echo "error: $d/$f is missing or empty" >&2; bad=1
    elif ! _device_private "$d/$f"; then
      echo "error: $d/$f can be read by other users; run: chmod 600 \"$d/$f\"" >&2; bad=1
    fi
  done
  for f in "$d"/profiles/*.mobileprovision; do [ -f "$f" ] && n=$((n + 1)); done
  [ "$n" -gt 0 ] || { echo "error: no provisioning profiles: put one .mobileprovision per bundle id in $d/profiles/" >&2; bad=1; }
  case "${TEAM_ID:-}" in
    "") echo "error: set TEAM_ID to your Apple team ID (10 letters and digits, Apple Developer > Membership)" >&2; bad=1 ;;
    *[!A-Z0-9]*) echo "error: TEAM_ID must be 10 capital letters and digits (got \"$TEAM_ID\")" >&2; bad=1 ;;
    *) [ "${#TEAM_ID}" = 10 ] || { echo "error: TEAM_ID must be 10 characters (got ${#TEAM_ID})" >&2; bad=1; } ;;
  esac
  [ "$bad" = 0 ] || return 1
  MAIN_APP_BUNDLE_IDENTIFIER="${MAIN_APP_BUNDLE_IDENTIFIER:-com.$TEAM_ID.loopkit}"
  case "$MAIN_APP_BUNDLE_IDENTIFIER" in
    *[!A-Za-z0-9.-]*|.*|*.|*..*) echo "error: MAIN_APP_BUNDLE_IDENTIFIER=$MAIN_APP_BUNDLE_IDENTIFIER is not a bundle id" >&2; return 1 ;;
  esac
  export MAIN_APP_BUNDLE_IDENTIFIER
  echo "== Signing inputs: $d ($n profiles), team $TEAM_ID, app $MAIN_APP_BUNDLE_IDENTIFIER"
}
