# shellcheck shell=bash
# Sourced by setup-linux.sh and prepare-tools.sh: swift.org's Swift for this system, pinned with its SHA-256
# (docs/VERSIONS.md), unpacked to ~/.local/swift-<version> once. Downloaded from swift.org or, when that download fails,
# from the mirror (pinned-download.sh); the same pinned SHA-256 is checked either way.
#
#   SWIFT_VER     Swift release (default 6.4.3)
#   SWIFT_SHA256  expected SHA-256 of its archive (default: pinned for 6.4.3)
#   LOOP_LINUX_MIRROR  the mirror's base URL, or off (pinned-download.sh)
#   OS_RELEASE    the os-release file that names the system (default /etc/os-release; for tests)
# Sets SWIFT_DIR, SWIFT_FILE, SWIFT_OS and SWIFT_PLATFORM (empty: no swift.org build is pinned for this system).
# fetch_swift returns non-zero on failure (also in `if` / `||`, where `set -e` is off).
# shellcheck source=pinned-download.sh
. "$(dirname "${BASH_SOURCE[0]}")/pinned-download.sh"
SWIFT_VER="${SWIFT_VER:-6.4.3}"
SWIFT_DIR="$HOME/.local/swift-$SWIFT_VER"
# shellcheck disable=SC1090,SC1091 # the running system's file; in a subshell, so its variables stay there
SWIFT_OS="$(. "${OS_RELEASE:-/etc/os-release}" 2>/dev/null; echo "${ID:-}-${VERSION_ID:-}")"
SWIFT_PLATFORM="" SWIFT_FILE=""
case "$(uname -m)/$SWIFT_OS" in
  x86_64/ubuntu-26.04)  SWIFT_PLATFORM=ubuntu2604;         SWIFT_FILE="ubuntu26.04" ;;
  aarch64/ubuntu-26.04) SWIFT_PLATFORM=ubuntu2604-aarch64; SWIFT_FILE="ubuntu26.04-aarch64" ;;
  aarch64/fedora-*)     SWIFT_PLATFORM=ubi9-aarch64;       SWIFT_FILE="ubi9-aarch64" ;;
esac
if [ "$SWIFT_VER" = 6.4.3 ]; then
  case "$SWIFT_FILE" in
    ubuntu26.04)         SWIFT_SHA256="${SWIFT_SHA256:-0e408a922a6f00955cbc61ef7a1c40cee3bdbbecb7d50b98ad9aa3b943045613}" ;;
    ubuntu26.04-aarch64) SWIFT_SHA256="${SWIFT_SHA256:-5113532a8a9a915fb492c070270ae56eec9e2519f25f94e4742514320a8276b4}" ;;
    ubi9-aarch64)        SWIFT_SHA256="${SWIFT_SHA256:-49b07ec01f262f6f981cb8efd24dfa2fdb972746cdfa4edb8ebd9d4e4ec4b780}" ;;
  esac
fi

fetch_swift() {
  [ -n "$SWIFT_PLATFORM" ] || { echo "error: no pinned Swift for $(uname -m) $SWIFT_OS" >&2; return 1; }
  [ -x "$SWIFT_DIR/usr/bin/swift" ] && return 0
  local url="https://download.swift.org/swift-$SWIFT_VER-release/$SWIFT_PLATFORM/swift-$SWIFT_VER-RELEASE/swift-$SWIFT_VER-RELEASE-$SWIFT_FILE.tar.gz" tgz
  [ -n "${SWIFT_SHA256:-}" ] || echo "warning: no pinned SHA-256 for Swift $SWIFT_VER on $SWIFT_FILE: not checked" >&2
  tgz="$(mktemp "${TMPDIR:-/tmp}/swift.XXXXXX")" || return 1
  # IPv4: on some networks IPv6 to swift.org is many times slower
  pinned_download "$tgz" "${SWIFT_SHA256:-}" "$url" -4 || { rm -f "$tgz"; echo "error: no Swift $SWIFT_VER ($SWIFT_FILE)" >&2; return 1; }
  # Unpacked beside it and renamed when complete, so an interrupted run is not taken for a finished one.
  if ! { rm -rf "$SWIFT_DIR.partial" && mkdir -p "$SWIFT_DIR.partial" &&
         tar -xzf "$tgz" -C "$SWIFT_DIR.partial" --strip-components=1 &&
         rm -rf "$SWIFT_DIR" && mv "$SWIFT_DIR.partial" "$SWIFT_DIR"; }; then
    rm -f "$tgz"; echo "error: unpacking Swift $SWIFT_VER failed" >&2; return 1
  fi
  rm -f "$tgz"
}
