# shellcheck shell=bash
# Sourced by setup-linux.sh, get-xcode.sh and prepare-tools.sh: the simulator tool (x86Sim on x86-64, Arm64Sim on
# arm64), downloaded from its GitHub release (or, when that download fails, from the mirror: pinned-download.sh),
# checked and unpacked to SIM_DIR once per version. Sets SIM to its AppRun.
#
#   SIM_VER     release (default: pinned below)
#   SIM_SHA256  expected SHA-256 of the AppImage (default: pinned for the default arm64 release)
#   SIM_DIR     where it is unpacked (default ~/sim)
#   LOOP_LINUX_MIRROR  the mirror's base URL, or off (pinned-download.sh)
# fetch_sim returns non-zero on failure (also in `if` / `||`, where `set -e` is off).
# shellcheck source=pinned-download.sh
. "$(dirname "${BASH_SOURCE[0]}")/pinned-download.sh"
SIM_DIR="${SIM_DIR:-$HOME/sim}"
SIM="$SIM_DIR/squashfs-root/AppRun"
SIM_REPO=""   # stays empty on an unsupported CPU
case "$(uname -m)" in
  aarch64) SIM_REPO=arm64sim/arm64sim; SIM_VER="${SIM_VER:-v0.16.0.5}"; ASSET="arm64sim-${SIM_VER#v}-aarch64.AppImage" ;;
  x86_64)  SIM_REPO=x86sim/x86sim;     SIM_VER="${SIM_VER:-v0.17.0}";   ASSET="x86sim-${SIM_VER#v}-x86_64.AppImage" ;;
esac
# SHA-256 of the pinned releases (docs/VERSIONS.md). A download from the release is also checked against the release's
# own SHA256SUMS, which comes from the same place; one from the mirror only against this pin (the mirror has no
# SHA256SUMS). Another SIM_VER needs its own SIM_SHA256, and without one the mirror is not used.
case "${ASSET:-}" in
  arm64sim-0.16.0.5-aarch64.AppImage) SIM_SHA256="${SIM_SHA256:-0e6e8ce8f8e141a57132dab63714ca6301a76264f50aed6ddd45e4b13c42d295}" ;;
  x86sim-0.17.0-x86_64.AppImage)      SIM_SHA256="${SIM_SHA256:-062efce75951d68cb22ee7e0d739a4c9eddebea075787af0a09dfaccdeb56ee2}" ;;
esac

fetch_sim() {
  [ "$(uname -s)" = Linux ] && [ -n "$SIM_REPO" ] || {
    echo "the simulator tool runs on Linux on x86-64 or arm64, not on $(uname -s) $(uname -m)" >&2; return 1; }
  [ -x "$SIM" ] && [ "$(cat "$SIM_DIR/.version" 2>/dev/null)" = "$SIM_VER" ] && return 0
  local base="https://github.com/$SIM_REPO/releases/download/$SIM_VER"
  # A subshell for the change of folder; each step chained, since set -e does not apply here.
  (
    mkdir -p "$SIM_DIR" && cd "$SIM_DIR" &&
    pinned_download "$ASSET" "${SIM_SHA256:-}" "$base/$ASSET" &&   # the pinned hash, if any (upstream or the mirror)
    if [ "$PINNED_SOURCE" = upstream ]; then
      # and the release's SHA256SUMS: refuse a download that does not match the release
      curl -fsSL --retry 3 -o SHA256SUMS "$base/SHA256SUMS" && grep " $ASSET\$" SHA256SUMS | sha256sum -c -
    fi &&
    chmod +x "$ASSET" && rm -rf squashfs-root &&
    ./"$ASSET" --appimage-extract >/dev/null &&
    rm -f "$ASSET" &&                                     # unpacked; the AppImage itself is not needed again
    echo "$SIM_VER" > .version
  ) || { echo "downloading the simulator tool $SIM_REPO $SIM_VER failed" >&2; return 1; }
}
