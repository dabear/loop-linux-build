#!/usr/bin/env bash
# One-line install and run on Linux:
#   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
# Uses Docker when available, else installs natively (NATIVE=1 forces that). Settings (XCODE_SRC, XCODE_FROM,
# LOOP_REF, BUILD_ONLY, ...) pass through as environment variables:
#   curl -fsSL .../get.sh | XCODE_FROM=me@my-mac LOOP_REF=dev bash
set -euo pipefail
DIR="${DIR:-$HOME/loop-linux-build}"
command -v git >/dev/null || { sudo apt-get install -y -qq git 2>/dev/null || sudo dnf install -y -q git; }
if [ -d "$DIR/.git" ]; then git -C "$DIR" pull -q --ff-only; else git clone -q https://github.com/dabear/loop-linux-build.git "$DIR"; fi
# Docker when it is usable (the primary path: nothing installed on the host), else the native setup.
if [ "${NATIVE:-0}" != 1 ] && command -v docker >/dev/null && docker info >/dev/null 2>&1; then
  exec "$DIR/build-in-docker.sh"
fi
exec "$DIR/run-on-linux.sh"
