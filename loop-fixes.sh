#!/usr/bin/env bash
# Small fixes to Loop's source that a Linux build needs, and the hook that records build details in the app. Each is
# idempotent; the fixes are listed in docs/TROUBLESHOOTING.md.
# Usage: loop-fixes.sh <LoopWorkspace checkout>
set -euo pipefail
SRC="${1:?usage: $0 <LoopWorkspace checkout>}"
[ -d "$SRC" ] || { echo "not a folder: $SRC" >&2; exit 1; }

fix() { printf '  fix: %s\n' "$*"; }

# capture-build-details.sh runs `popd .`: macOS's bash 3.2 ignores the argument, bash 5 rejects it.
# Matches `popd .` followed by a space or the end of the line.
f="$SRC/Loop/Scripts/capture-build-details.sh"
if [ -f "$f" ] && grep -qE 'popd \.( |$)' "$f"; then
  # (not sed -i: its options differ between GNU and BSD sed; cat keeps the file's mode)
  sed -E 's/popd \.( |$)/popd\1/' "$f" >"$f.fixed" && cat "$f.fixed" >"$f" && rm -f "$f.fixed"
  fix "Loop/Scripts/capture-build-details.sh: popd . -> popd"
else
  fix "Loop/Scripts/capture-build-details.sh: not needed (already fixed, or no popd .)"
fi

# Traceability, not a fix: Loop's "Capture Build Details" phase writes BuildDetails.plist into the app (git revision,
# build date, Xcode version). Appended to that script, so it runs inside the build, before the app is signed: it adds
# the lines of .loop-linux-build-details at the workspace root (written by build-loop.sh: toolchain, source, CI run) as
# loop-linux-build-* keys, fills in the workspace branch (empty on the detached checkout this project builds), and
# adds the toolchain to the Xcode version. Nothing in the app's name, icon or screens changes. Never fails the build.
MARK="# loop-linux-build: build details"
if [ -f "$f" ] && ! grep -qF "$MARK" "$f"; then
  cat >>"$f" <<'EOF'

# loop-linux-build: build details (added by loop-linux-build's loop-fixes.sh; see its README)
lb_details="$(cd "$(dirname "$0")/../.." && pwd)/.loop-linux-build-details"
if [ -f "$lb_details" ]; then
  lb_toolchain=""
  while IFS= read -r lb_line; do
    case "$lb_line" in *=*) ;; *) continue ;; esac
    [ "${lb_line%%=*}" = loop-linux-build-toolchain ] && lb_toolchain="${lb_line#*=}"
    plutil -replace "${lb_line%%=*}" -string "${lb_line#*=}" "${info_plist_path}" \
      || echo "WARN: could not record ${lb_line%%=*}" >&2
  done < "$lb_details"
  if [ -n "$lb_toolchain" ]; then
    plutil -replace com-loopkit-Loop-xcode-version -string "${xcode_build_version:-} (Linux: ${lb_toolchain})" \
      "${info_plist_path}" || echo "WARN: could not record the toolchain in com-loopkit-Loop-xcode-version" >&2
  fi
  echo "loop-linux-build: build details recorded in ${info_plist_path}"
fi
EOF
  fix "Loop/Scripts/capture-build-details.sh: records the toolchain and source in BuildDetails.plist"
elif [ -f "$f" ]; then
  fix "Loop/Scripts/capture-build-details.sh: build details already recorded"
else
  echo "!! Loop/Scripts/capture-build-details.sh not found: the build details (toolchain, source) are not recorded in the app"
fi
