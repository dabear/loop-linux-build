#!/usr/bin/env bash
# Small fixes to Loop's source that a Linux build needs. Each is idempotent and listed in docs/TROUBLESHOOTING.md.
# Usage: loop-fixes.sh <LoopWorkspace checkout>
set -euo pipefail
SRC="${1:?usage: $0 <LoopWorkspace checkout>}"
[ -d "$SRC" ] || { echo "not a folder: $SRC" >&2; exit 1; }

fix() { printf '  fix: %s\n' "$*"; }

# capture-build-details.sh runs `popd .`: macOS's bash 3.2 ignores the argument, bash 5 rejects it.
# Matches `popd .` followed by a space or the end of the line.
f="$SRC/Loop/Scripts/capture-build-details.sh"
if [ -f "$f" ] && grep -qE 'popd \.( |$)' "$f"; then
  sed -i -E 's/popd \.( |$)/popd\1/' "$f"
  fix "Loop/Scripts/capture-build-details.sh: popd . -> popd"
else
  fix "Loop/Scripts/capture-build-details.sh: not needed (already fixed, or no popd .)"
fi
