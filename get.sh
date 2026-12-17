#!/usr/bin/env bash
# One-line install and run on Linux:
#   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
# Clones this repository into ~/loop-linux-build (or updates it) and checks out its latest release tag (vX.Y.Z), so a
# change on the main branch does not reach you until it is released. With no release tag yet it uses main, and says
# so. LOOP_LINUX_BUILD_REF picks another tag, a branch (main for the newest scripts) or a commit:
#   curl -fsSL .../get.sh | LOOP_LINUX_BUILD_REF=main bash
# Uses Docker when it is installed, else installs natively (NATIVE=1 forces that). Settings (XCODE_SRC, XCODE_FROM,
# LOOP_BRANCH, BUILD_ONLY, ...) pass through as environment variables:
#   curl -fsSL .../get.sh | XCODE_FROM=me@my-mac LOOP_BRANCH=dev bash
# Without Xcode it stops after the clone, before any long download, and names the one-off command that downloads it
# (get-xcode.sh, run by you); it never signs in to Apple by itself.
set -euo pipefail

# Everything is in a function so that bash reads the whole script before running any of it: under `curl | bash` a
# command that reads standard input would otherwise swallow the rest of the script.
main() {
  local dir="${DIR:-$HOME/loop-linux-build}" ref="${LOOP_LINUX_BUILD_REF:-}" target
  local repo="${LOOP_LINUX_BUILD_REPO:-https://github.com/dabear/loop-linux-build.git}"
  if ! command -v git >/dev/null; then
    echo "== Installing git (needs sudo)"
    if command -v apt-get >/dev/null; then sudo apt-get update -qq; sudo apt-get install -y -qq git
    elif command -v dnf >/dev/null; then sudo dnf install -y -q git
    else echo "git is not installed; install it and run this again" >&2; exit 1
    fi
  fi
  if [ -d "$dir/.git" ]; then
    if [ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]; then
      echo "could not update $dir: files were changed there. See: git -C \"$dir\" status" >&2; exit 1
    fi
    git -C "$dir" fetch -q --tags --force --prune origin || {
      echo "could not update $dir from $(git -C "$dir" remote get-url origin) (network?)" >&2; exit 1; }
  elif [ -e "$dir" ]; then
    echo "$dir exists but is not a clone of this project; move it away, or set DIR to another folder" >&2; exit 1
  else
    git clone -q "$repo" "$dir"
  fi

  # Which version of the scripts: LOOP_LINUX_BUILD_REF, else the newest release tag, else main
  if [ -z "$ref" ]; then
    ref="$(git -C "$dir" tag -l | grep -E '^v?[0-9]+(\.[0-9]+)*$' | sort -V | tail -n 1)" || ref=""
    if [ -n "$ref" ]; then
      echo "== Using the latest release of these scripts, $ref (LOOP_LINUX_BUILD_REF=main for the newest)"
    else
      ref=main
      echo "== No release of these scripts is tagged yet: using the main branch, which can change at any time"
    fi
  fi
  if git -C "$dir" rev-parse -q --verify "refs/remotes/origin/$ref^{commit}" >/dev/null; then
    target="origin/$ref"   # a branch: its newest commit
  elif git -C "$dir" rev-parse -q --verify "$ref^{commit}" >/dev/null; then
    target="$ref"          # a tag or a commit
  else
    echo "LOOP_LINUX_BUILD_REF=$ref is not a tag, branch or commit of $repo" >&2; exit 1
  fi
  git -C "$dir" checkout -q --detach "$target"
  echo "== Scripts in $dir: $ref, commit $(git -C "$dir" rev-parse --short HEAD)"

  # Docker when it is installed (the primary path: nothing installed on the host). If it is installed but not usable,
  # build-in-docker.sh says why, rather than quietly installing everything on the host instead.
  if [ "${NATIVE:-0}" != 1 ] && command -v docker >/dev/null; then
    exec "$dir/build-in-docker.sh" </dev/null
  fi
  if [ "${NATIVE:-0}" != 1 ]; then
    echo "== Docker is not installed: setting up on this computer itself (needs sudo; Ubuntu 26.04+ or Fedora 41+)."
    echo "   To use Docker instead, install it (https://docs.docker.com/engine/install/) and run this again."
  fi
  exec "$dir/run-on-linux.sh" </dev/null
}

main "$@"
