#!/usr/bin/env bash
# Sign an unsigned device build of Loop (build-loop.sh with BUILD_TARGET=device makes one) and pack it as an .ipa, as
# Xcode's manual signing would: every bundle with its own provisioning profile and the entitlements Loop's project asks
# for, each checked against that profile first. Afterwards the signatures are read back from the .ipa and checked.
# Development, Ad Hoc and App Store profiles (with an Apple Development or Apple Distribution certificate) are all
# accepted, with the same checks. Details: docs/SIGNING-DESIGN.md.
#
#   usage: ./sign-loop.sh Loop.app out/Loop.ipa
#   SIGNING_DIR, TEAM_ID, MAIN_APP_BUNDLE_IDENTIFIER, DEVICE_BUILD_ACK=1   see device-build.sh
#   LOOP_DIR   the Loop project in the LoopWorkspace checkout, for its entitlements files (default ~/src/LoopWorkspace/Loop)
#   RCODESIGN  rcodesign to sign with (default: on PATH, else ~/.local/bin/rcodesign, where x86sim dev setup puts it)
# The certificate's password reaches rcodesign and openssl as a file path only: never an argument, never printed.
# Nothing is signed when a check fails; a signed .ipa that fails the checks afterwards is not kept.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="${1:?usage: $0 Loop.app OUT.ipa}"
IPA="${2:?usage: $0 Loop.app OUT.ipa}"
die() { echo "error: $*" >&2; exit 1; }
step() { printf '\n== %s\n' "$*"; }

. "$HERE/device-build.sh"
device_check_ack || exit 1
[ -n "${DEVICE_WARNED:-}" ] || device_warning start   # build-loop.sh has printed it already
umask 077
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sign-loop.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT TERM
device_readable_copy "$TMP/signing" || exit 1
device_check_inputs "$HERE" || exit 1
APP="${APP%/}"
[ -f "$APP/Info.plist" ] || die "$APP is not an app bundle (no Info.plist)"
LOOP_DIR="${LOOP_DIR:-$HOME/src/LoopWorkspace/Loop}"
[ -d "$LOOP_DIR" ] || die "LOOP_DIR=$LOOP_DIR is not a folder: it should be the Loop project in the LoopWorkspace checkout"
RCODESIGN="${RCODESIGN:-$(command -v rcodesign || echo "$HOME/.local/bin/rcodesign")}"
[ -x "$RCODESIGN" ] || die "rcodesign not found: x86sim dev setup installs it (setup-linux.sh runs that), or set RCODESIGN"
export RCODESIGN
for t in openssl python3 zip unzip; do command -v "$t" >/dev/null || die "$t is not installed"; done
case "$IPA" in /*) ;; *) IPA="$PWD/$IPA" ;; esac

SIGN="$(cd "$SIGNING_DIR" && pwd -P)"
# What was checked (certificate name, bundle IDs, profiles, expiry, entitlements; no key, no password), written next to
# the .ipa only once the signed app has passed the checks afterwards
SUMMARY="$(dirname "$IPA")/signing-summary.md"
rm -f "$SUMMARY"

step "Check the profiles and the entitlements (nothing is signed if this fails)"
mkdir "$TMP/plan"
python3 "$HERE/tools/loop-signing.py" plan "$APP" "$SIGN" "$LOOP_DIR" "$TMP/plan"

step "Sign inside-out with rcodesign"
mkdir "$TMP/Payload"
chmod 755 "$TMP/Payload"
cp -a "$APP" "$TMP/Payload/"
STAGED="$TMP/Payload/$(basename "$APP")"
chmod -R u+w "$STAGED"
# --shallow: each bundle is signed once, nested ones first, each with its own settings
sign() {
  if ! "$RCODESIGN" sign --shallow --p12-file "$SIGN/cert.p12" --p12-password-file "$SIGN/cert.password" \
      --team-name "$TEAM_ID" --timestamp-url none "$@" >>"$TMP/rcodesign.log" 2>&1; then
    tail -n 20 "$TMP/rcodesign.log" >&2
    die "rcodesign could not sign ${*: -1}"
  fi
}
n=0
# Frameworks and loose dylibs first, deepest first (-depth), with no entitlements, as Xcode signs them
while IFS= read -r -d '' f; do
  sign "$f"
  n=$((n + 1))
done < <(find "$STAGED" -depth \( \( -type d -name '*.framework' \) -o \( -type f -name '*.dylib' -not -path '*.framework/*' \) \) -print0)
echo "   signed $n frameworks and libraries"
# Then each bundle with its profile embedded and its entitlements: extensions, the watch app, the app (plan.tsv's order)
while IFS=$'\t' read -r rel prof ent ident target; do
  cp "$prof" "$TMP/Payload/$rel/embedded.mobileprovision"
  sign --entitlements-xml-file "$ent" "$TMP/Payload/$rel"
  echo "   signed $rel ($target, $ident)"
done <"$TMP/plan/plan.tsv"

step "Pack $(basename "$IPA")"
mkdir -p "$(dirname "$IPA")"
rm -f "$IPA" "$IPA.partial"
(cd "$TMP" && zip -qry -X "$IPA.partial" Payload)

step "Check every bundle in the .ipa: signature, team, certificate, entitlements, embedded profile"
mkdir "$TMP/check"
unzip -q "$IPA.partial" -d "$TMP/check"
if ! python3 "$HERE/tools/loop-signing.py" verify "$TMP/check/Payload/$(basename "$APP")" "$TMP/plan"; then
  rm -f "$IPA.partial"
  die "the signed app failed the checks above, so no .ipa was kept"
fi
mv "$IPA.partial" "$IPA"
cp "$TMP/plan/summary.md" "$SUMMARY"
echo "signed: $IPA ($(du -h "$IPA" | cut -f1)); what was checked: $SUMMARY"
[ -n "${DEVICE_WARNED:-}" ] || device_warning end
