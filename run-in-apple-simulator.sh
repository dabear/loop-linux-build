#!/usr/bin/env bash
# On a Mac with Xcode: install and run a simulator build of an app (for example the Loop.app built on Linux)
# in Apple's Simulator, then take a screenshot and show the app's log.
#
#   usage: ./run-in-apple-simulator.sh [Loop.app.tar.gz | Loop.app]
#          (default: out/Loop.app.tar.gz, else out/Loop.app, next to this script)
#   DEVICE   simulator device name (default "Loop Linux build"); created if missing
#   MODEL    device type (default: the newest iPhone 17 Pro type)
#   RUNTIME  iOS runtime identifier (default: the newest installed iOS runtime)
#   ERASE    1 (default): erase an existing device of that name first, so the app starts on a clean phone
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEVICE="${DEVICE:-Loop Linux build}"
OUT="$HERE/out"
die() { echo "error: $*" >&2; exit 1; }
. "$HERE/safety.sh"

xcrun --find simctl >/dev/null 2>&1 || die "Xcode (xcrun simctl) not found; install Xcode and open it once"
[ -x /usr/libexec/PlistBuddy ] || die "/usr/libexec/PlistBuddy not found"

INPUT="${1:-}"
if [ -z "$INPUT" ]; then
  if [ -e "$OUT/Loop.app.tar.gz" ]; then INPUT="$OUT/Loop.app.tar.gz"
  elif [ -d "$OUT/Loop.app" ]; then INPUT="$OUT/Loop.app"
  else die "no app given and neither $OUT/Loop.app.tar.gz nor $OUT/Loop.app exists"; fi
fi
INPUT="${INPUT%/}"   # "Loop.app/" (as shell completion writes it) is a .app too
[ -e "$INPUT" ] || die "app not found: $INPUT"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/apple-sim.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
case "$INPUT" in
  *.tar.gz|*.tgz)
    tar -xzf "$INPUT" -C "$TMP"
    APP="$(find "$TMP" -maxdepth 2 -name '*.app' -type d | head -1)"
    [ -n "$APP" ] || die "no .app inside $INPUT" ;;
  *.app) APP="$INPUT" ;;
  *) die "expected a .app folder or a .tar.gz: $INPUT" ;;
esac
[ -f "$APP/Info.plist" ] || die "$APP has no Info.plist"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
EXEC="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"
echo "app: $APP ($BUNDLE_ID, executable $EXEC)"
[ -f "$INPUT" ] && echo "SHA-256 of $(basename "$INPUT"): $(shasum -a 256 "$INPUT" | cut -d' ' -f1)"
# A simulator app runs as your own user on this Mac: say so before it is installed and launched
echo "!! The Simulator runs this app's code as your user on this Mac: use only apps you built yourself or trust."
safety_notice

# Runtime: the newest installed iOS one
if [ -z "${RUNTIME:-}" ]; then
  RUNTIME="$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x.get("platform", "iOS") == "iOS" and x.get("isAvailable", True)]
r.sort(key=lambda x: [int(p) for p in x["version"].split(".")])
print(r[-1]["identifier"] if r else "")')"
fi
[ -n "$RUNTIME" ] || die "no iOS simulator runtime installed (Xcode > Settings > Components)"

# Model: the newest "iPhone 17 Pro" device type (not Pro Max)
if [ -z "${MODEL:-}" ]; then
  MODEL="$(xcrun simctl list devicetypes -j | python3 -c '
import json, sys
t = [x["identifier"] for x in json.load(sys.stdin)["devicetypes"] if x["name"] == "iPhone 17 Pro"]
print(t[-1] if t else "")')"
  [ -n "$MODEL" ] || die "no iPhone 17 Pro device type found; set MODEL to a name from: xcrun simctl list devicetypes"
fi
echo "runtime: $RUNTIME, model: $MODEL"

# Device: reuse one with this name on this runtime, else create it
UDID="$(xcrun simctl list devices -j | DEVICE="$DEVICE" RUNTIME="$RUNTIME" python3 -c '
import json, os, sys
d = json.load(sys.stdin)["devices"].get(os.environ["RUNTIME"], [])
m = [x["udid"] for x in d if x["name"] == os.environ["DEVICE"] and x.get("isAvailable", True)]
print(m[0] if m else "")')"
if [ -z "$UDID" ]; then
  UDID="$(xcrun simctl create "$DEVICE" "$MODEL" "$RUNTIME")"
  echo "created simulator '$DEVICE': $UDID"
elif [ "${ERASE:-1}" = 1 ]; then
  echo "erasing simulator '$DEVICE': $UDID"
  xcrun simctl shutdown "$UDID" 2>/dev/null || true   # already shut down is fine
  xcrun simctl erase "$UDID"
else
  echo "using simulator '$DEVICE': $UDID"
fi

xcrun simctl boot "$UDID" 2>/dev/null || true   # already booted is fine
xcrun simctl bootstatus "$UDID" -b
# The window: Xcode 27 calls the app DeviceHub, older Xcodes Simulator. Not needed for the steps below.
DEV="$(xcode-select -p)"
for ui in "$DEV/../Applications/DeviceHub.app" "$DEV/Applications/Simulator.app"; do
  if [ -d "$ui" ]; then open -a "$ui" --args -CurrentDeviceUDID "$UDID" || true; break; fi
done

if ! xcrun simctl install "$UDID" "$APP"; then
  echo "install failed; re-signing ad hoc (codesign --force --deep --sign -) and retrying"
  if [ "$APP" = "$INPUT" ]; then   # do not modify the caller's folder
    cp -R "$APP" "$TMP/resigned.app" && APP="$TMP/resigned.app"
  fi
  codesign --force --deep --sign - "$APP"
  xcrun simctl install "$UDID" "$APP"
fi

xcrun simctl launch "$UDID" "$BUNDLE_ID"
sleep 15
mkdir -p "$OUT"
xcrun simctl io "$UDID" screenshot "$OUT/apple-sim-screenshot.png"

echo
echo "== Recent log lines of $EXEC"
xcrun simctl spawn "$UDID" log show --last 1m --predicate "process == \"$EXEC\"" | tail -40 || true

echo
echo "== Outputs"
ls -lh "$OUT"
echo "simulator device: $DEVICE ($UDID); remove it with: xcrun simctl delete $UDID"
