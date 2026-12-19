#!/usr/bin/env bash
# One-off: download Xcode.xip from Apple with your Apple ID, with x86Sim's own Apple sign-in, for the iOS SDK the build
# needs. Run it yourself, once; the build scripts never sign in to Apple. Later runs find the .xip and do nothing.
#
#   ./get-xcode.sh            on Linux, here (in a terminal or not)
#   ./get-xcode.sh --docker   in this project's Docker image (Linux, or any computer with Docker); nothing installed here
#
#   APPLE_ID                the Apple ID's email address (required; a free Apple ID is enough)
#   APPLE_ID_PASSWORD       its password, or
#   APPLE_ID_PASSWORD_FILE  a file holding it; in a terminal with neither, the password is asked for
#   APPLE_2FA_CODE          a two-factor code made beforehand on a trusted iPhone, iPad or Mac (README, "Get Xcode from
#                           Apple"); or APPLE_2FA_CODE_FILE. Without one, in a terminal, x86Sim asks when Apple wants one
#   ACCEPT_APPLE_TERMS=1    you accept Apple's Xcode and Apple SDKs Agreement (required; read it first, see below)
#   XCODE_VERSION           default 27.0, the Xcode that matches the default iOS runtime (RUNTIME_BUILD 24A434)
#   XCODE_DIR               where Xcode_<version>.xip goes (default ~/xcode, where the build scripts look)
#   SIM                     the simulator tool to use (default: downloaded to SIM_DIR, ~/sim, as setup-linux.sh does;
#                           LOOP_LINUX_MIRROR as there)
#   LOOP_IMAGE              --docker: a prebuilt image of this project to use instead of building loop-linux-build
# The password goes to x86Sim in a 0600 temporary file, removed at exit; it is never on a command line or printed.
# Exits non-zero, with what to do, when the sign-in or the download fails.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
die() { echo "error: $*" >&2; exit 1; }
fail() { local rc="$1"; shift; echo "error: $*" >&2; exit "$rc"; }   # keeps x86Sim's exit code
step() { printf '\n== %s\n' "$*"; }

DOCKER=0
case "${1:-}" in
  "") ;;
  --docker) DOCKER=1 ;;
  -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  *) die "unknown option $1 (use --docker, or --help)" ;;
esac

XCODE_VERSION="${XCODE_VERSION:-27.0}"
XCODE_DIR="${XCODE_DIR:-$HOME/xcode}"
case "$XCODE_DIR" in /*) ;; *) XCODE_DIR="$PWD/$XCODE_DIR" ;; esac
TERMS_URL="https://www.apple.com/legal/sla/docs/xcode.pdf"

# Xcode_<version>.xip, as Apple names it; a .0 release may come without the .0 (Xcode_27.xip)
present_xip() {
  local f
  for f in "$XCODE_DIR/Xcode_$XCODE_VERSION.xip" "$XCODE_DIR/Xcode_${XCODE_VERSION%.0}.xip"; do
    [ -f "$f" ] && { echo "$f"; return 0; }
  done
  return 1
}

done_msg() {
  echo "Xcode.xip: $1"
  echo "The build scripts find it there (~/xcode/Xcode*.xip), or point them at it: XCODE_SRC=$1"
}

if xip="$(present_xip)"; then
  echo "== Xcode $XCODE_VERSION is already downloaded; nothing to do."
  done_msg "$xip"
  exit 0
fi

# Apple's terms: only the user can accept them, and only with ACCEPT_APPLE_TERMS=1.
if [ "${ACCEPT_APPLE_TERMS:-0}" != 1 ]; then
  die "Apple's terms are not accepted, so nothing was downloaded.
  Downloading Xcode means accepting Apple's Xcode and Apple SDKs Agreement ($TERMS_URL).
  It allows Xcode and Apple's SDKs only on Apple-branded computers: on a Linux PC, a server or a GitHub runner that
  is not a Mac, downloading and using them is outside those terms. This project does not decide this for you.
  If you have read the agreement and accept it, run again with ACCEPT_APPLE_TERMS=1, for example:
    APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 $0${1:+ $1}"
fi

[ -n "${APPLE_ID:-}" ] || die "set APPLE_ID to your Apple ID's email address, for example:
    APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 $0${1:+ $1}"

# The two-factor code: digits only, so it can go on standard input as it is.
code="${APPLE_2FA_CODE:-}"
if [ -z "$code" ] && [ -n "${APPLE_2FA_CODE_FILE:-}" ]; then
  code="$(tr -d ' \r\n' <"$APPLE_2FA_CODE_FILE")" || die "cannot read APPLE_2FA_CODE_FILE"
fi
code="${code// /}"
case "$code" in *[!0-9]*) die "APPLE_2FA_CODE should be the digits of the code only" ;; esac

# The password, in a 0600 file in a 0700 folder that is removed at exit (also on Ctrl-C).
umask 077
TMP="$(mktemp -d "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/get-xcode.XXXXXX")"
CONTAINER=""
cleanup() {
  [ -z "$CONTAINER" ] || docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
PWFILE="$TMP/password"
if [ -n "${APPLE_ID_PASSWORD_FILE:-}" ]; then
  [ -r "$APPLE_ID_PASSWORD_FILE" ] && [ -s "$APPLE_ID_PASSWORD_FILE" ] ||
    die "APPLE_ID_PASSWORD_FILE=$APPLE_ID_PASSWORD_FILE is missing, empty or not readable"
  cp "$APPLE_ID_PASSWORD_FILE" "$PWFILE"
elif [ -n "${APPLE_ID_PASSWORD:-}" ]; then
  printf '%s' "$APPLE_ID_PASSWORD" >"$PWFILE"   # printf is a shell builtin: the password is not on a command line
elif [ -t 0 ]; then
  pw=""
  read -rs -p "Apple ID password for $APPLE_ID: " pw; echo
  [ -n "$pw" ] || die "no password given"
  printf '%s' "$pw" >"$PWFILE"
  pw=""
else
  die "no password: set APPLE_ID_PASSWORD, or APPLE_ID_PASSWORD_FILE to a file holding it (or run this in a terminal)"
fi
unset APPLE_ID_PASSWORD pw   # not passed on to x86Sim or Docker
chmod 600 "$PWFILE"

# --docker: the same script in the project's image, as you (your user ID), with only XCODE_DIR mounted writable and
# the password as a mounted file (container environment variables show in `docker inspect`). The container and its
# home (with x86Sim's session) are removed afterwards.
if [ "$DOCKER" = 1 ]; then
  command -v docker >/dev/null || die "Docker is not installed; run ./get-xcode.sh without --docker on Linux"
  docker info >/dev/null 2>&1 || die "Docker is not running, or your user may not use it (see build-in-docker.sh)"
  mkdir -p "$XCODE_DIR"
  [ -z "$code" ] || printf '%s\n' "$code" >"$TMP/code"
  IMAGE="${LOOP_IMAGE:-loop-linux-build}"
  if [ -n "${LOOP_IMAGE:-}" ]; then
    # A prebuilt image of this project (GitHub Actions pulls it from GitHub Container Registry)
    step "Docker image: $LOOP_IMAGE (prebuilt)"
    docker image inspect "$LOOP_IMAGE" >/dev/null 2>&1 || docker pull -q "$LOOP_IMAGE" >/dev/null \
      || die "could not pull $LOOP_IMAGE; unset LOOP_IMAGE to build the image here"
  else
    . "$HERE/safety.sh"
    check_no_signing_files "$HERE" || exit 1   # this folder is the image's build context
    step "Docker image (the first time: about 15 minutes; later runs reuse it)"
    docker build -q --network host -t loop-linux-build "$HERE" >/dev/null
  fi
  step "get-xcode.sh in the container (XCODE_DIR $XCODE_DIR mounted writable for this run only)"
  CONTAINER="loop-linux-get-xcode-$$"
  tty=(); [ -t 0 ] && [ -t 1 ] && tty=(-it)
  status=0
  docker run --rm ${tty[@]+"${tty[@]}"} --name "$CONTAINER" --network host --user "$(id -u):$(id -g)" \
    --mount "type=bind,src=$XCODE_DIR,dst=/xcode" \
    --mount "type=bind,src=$TMP,dst=/run/get-xcode,readonly" \
    -e HOME=/tmp/home -e XCODE_DIR=/xcode -e APPLE_ID_PASSWORD_FILE=/run/get-xcode/password \
    -e APPLE_2FA_CODE_FILE="${code:+/run/get-xcode/code}" \
    -e APPLE_ID -e XCODE_VERSION -e ACCEPT_APPLE_TERMS -e SIM_VER -e SIM_SHA256 -e LOOP_LINUX_MIRROR \
    "$IMAGE" ./get-xcode.sh || status=$?
  CONTAINER=""
  [ "$status" = 0 ] || exit "$status"   # the container said what went wrong
  xip="$(present_xip)" || die "the container finished but no Xcode_$XCODE_VERSION.xip is in $XCODE_DIR"
  echo; done_msg "$xip"
  exit 0
fi

if [ -n "${SIM:-}" ]; then
  [ -x "$SIM" ] || die "SIM=$SIM is not an executable"
else
  step "Simulator tool (its Apple sign-in and download)"
  . "$HERE/fetch-sim.sh"
  fetch_sim || die "could not get the simulator tool; on a computer that is not Linux use: $0 --docker"
fi

step "Apple's terms: accepted with ACCEPT_APPLE_TERMS=1"
"$SIM" account agree --yes </dev/null || fail $? "x86Sim could not record that the terms are accepted"

step "Sign in to Apple as $APPLE_ID"
rc=0
if [ -n "$code" ]; then
  # No terminal on standard input: x86Sim reads the code from it when Apple asks for one.
  printf '%s\n' "$code" | "$SIM" account login "$APPLE_ID" --password-file "$PWFILE" || rc=$?
elif [ -t 0 ]; then
  echo "If Apple asks for a two-factor code, it shows on your trusted devices; type it here."
  "$SIM" account login "$APPLE_ID" --password-file "$PWFILE" || rc=$?
else
  "$SIM" account login "$APPLE_ID" --password-file "$PWFILE" </dev/null || rc=$?
fi
if [ "$rc" != 0 ]; then
  hint="check the Apple ID and password (x86Sim's message above says what Apple answered)."
  if [ -z "$code" ] && [ ! -t 0 ]; then
    hint="$hint
  If Apple asked for a two-factor code: there is no terminal to type it in, so make one on a trusted device
  (iPhone or iPad: Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code;
  Mac: System Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code) and run
  again within a few minutes
  with APPLE_2FA_CODE=123456. Or run this in a terminal."
  elif [ -n "$code" ]; then
    hint="$hint
  A two-factor code is valid for a few minutes and only once: make a new one and run again."
  fi
  fail "$rc" "the sign-in to Apple failed (exit $rc): $hint"
fi

step "Download Xcode $XCODE_VERSION to $XCODE_DIR (several GB; resumes if interrupted)"
mkdir -p "$XCODE_DIR"
rc=0
"$SIM" account download-xcode "$XCODE_VERSION" --dir "$XCODE_DIR" --no-setup --password-file "$PWFILE" </dev/null || rc=$?
if [ "$rc" != 0 ]; then
  hint="run this again to resume."
  case "$XCODE_VERSION" in *.0) hint="$hint If Apple lists this release without the .0, use XCODE_VERSION=${XCODE_VERSION%.0}." ;; esac
  fail "$rc" "downloading Xcode $XCODE_VERSION failed (exit $rc): $hint
  A new Apple ID may first need to accept the Apple Developer Agreement once at https://developer.apple.com/account"
fi
xip="$(present_xip)" || die "x86Sim finished, but no Xcode_$XCODE_VERSION.xip is in $XCODE_DIR (see its output above)"
echo; done_msg "$xip"
