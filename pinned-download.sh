# shellcheck shell=bash
# Sourced by fetch-sim.sh and fetch-swift.sh: a download pinned by its SHA-256, from its upstream URL or, only when that
# download fails, from this project's mirror of the pinned files (github.com/dabear/loop-linux-build-cache, one release
# per set of pins; docs/VERSIONS.md). The same pinned SHA-256 is checked either way. A file that does not match is
# refused, and the mirror is not tried for it: a wrong file is a problem to look at, not a download to repeat.
#
#   LOOP_LINUX_MIRROR  the mirror's base URL; the file is fetched as <base>/<file name> (default: the release of the
#                      current pins, below). off: no mirror
#
# pinned_download OUT SHA256 URL [CURL_OPTION...]
#   Downloads URL to OUT and checks it against SHA256 (empty: not checked, and no mirror, which has only pinned files).
#   On the mirror the file has the name URL ends in. Says which source it used, and sets PINNED_SOURCE to upstream or
#   mirror. Returns non-zero, with a message, when neither download works or the file does not match.
LOOP_LINUX_MIRROR_DEFAULT=https://github.com/dabear/loop-linux-build-cache/releases/download/pins-2026-12-17

pinned_sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

pinned_download() {
  local out="$1" sha="$2" url="$3" mirror file from got
  shift 3
  mirror="${LOOP_LINUX_MIRROR:-$LOOP_LINUX_MIRROR_DEFAULT}"
  mirror="${mirror%/}"
  file="${url##*/}"
  PINNED_SOURCE=""
  rm -f "$out"
  if curl -fsSL --retry 3 "$@" -o "$out" "$url"; then
    PINNED_SOURCE=upstream from="$url"
  else
    rm -f "$out"
    if [ "$mirror" = off ]; then
      echo "error: downloading $file failed ($url); no mirror (LOOP_LINUX_MIRROR=off)" >&2; return 1
    elif [ -z "$sha" ]; then
      echo "error: downloading $file failed ($url); not tried from the mirror, since no SHA-256 is pinned for it" >&2; return 1
    fi
    echo "Downloading $file from upstream failed ($url); trying the mirror: $mirror/$file"
    if ! curl -fsSL --retry 3 "$@" -o "$out" "$mirror/$file"; then
      rm -f "$out"
      echo "error: downloading $file failed, from upstream ($url) and from the mirror ($mirror/$file)" >&2; return 1
    fi
    PINNED_SOURCE=mirror from="$mirror/$file"
  fi
  if [ -z "$sha" ]; then
    echo "$file: downloaded from $PINNED_SOURCE ($from); no pinned SHA-256, not checked"
    return 0
  fi
  got="$(pinned_sha256 "$out")"
  if [ "$got" != "$sha" ]; then
    rm -f "$out"
    echo "error: $file from $PINNED_SOURCE ($from) has SHA-256 $got, not the pinned $sha: refused" >&2
    return 1
  fi
  echo "$file: downloaded from $PINNED_SOURCE ($from); SHA-256 matches the pin"
}
