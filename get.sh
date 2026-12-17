#!/usr/bin/env bash
# One-line install and run on Linux:
#   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
# Settings (XCODE_SRC, XCODE_FROM, LOOP_REF, BUILD_ONLY, ...) pass through as environment variables:
#   curl -fsSL .../get.sh | XCODE_FROM=me@my-mac LOOP_REF=dev bash
set -euo pipefail
DIR="${DIR:-$HOME/loop-linux-build}"
command -v git >/dev/null || { sudo apt-get install -y -qq git 2>/dev/null || sudo dnf install -y -q git; }
if [ -d "$DIR/.git" ]; then git -C "$DIR" pull -q --ff-only; else git clone -q https://github.com/dabear/loop-linux-build.git "$DIR"; fi
exec "$DIR/run-on-linux.sh"
