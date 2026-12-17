#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2015 # checks are single-quoted on purpose (check ... eval '...' expands them later)
# Tests device builds and signing (BUILD_TARGET=device) without Apple credentials and without Docker or Linux:
# - a throwaway self-signed certificate made with openssl (deleted at the end, with everything else here);
# - synthetic provisioning profiles: plists in a CMS envelope signed with that certificate (the scripts, like x86Sim,
#   read the plist without checking Apple's signature, so they accept these);
# - Loop's real entitlements files, fetched read-only from LoopKit with gh (or LOOP_ENTITLEMENTS_DIR);
# - stand-ins that log their arguments: x86sim (xcodebuild copies a fake Loop.app), rcodesign (signs ad hoc with
#   macOS codesign, so the checks after signing must reject the result), openssl (runs the real one), docker, ssh,
#   rsync, uname.
# Checks: the opt-in, missing and unsafe inputs, wrong team, a profile lacking an entitlement, profile matching, the
# signing order, the checks after signing, the Docker, server and GitHub Actions plumbing, and that the certificate's
# password and private key never appear in any output, argument list or container variable.
#   tests/signing-flow.sh       (on a Mac: needs openssl, python3, cc, codesign, git, zip, unzip, and gh)
#   LOOP_ENTITLEMENTS_DIR=dir   a Loop project folder (with Loop/Loop.entitlements etc.) instead of fetching from GitHub
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
for t in openssl python3 cc codesign git zip unzip base64 tar; do
  command -v "$t" >/dev/null || { echo "skip: $t is not installed (this test runs on a Mac)"; exit 2; }
done
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin" "$T/tmp" "$T/home"
pass=0 failed=0 rc=0 last=""
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() {
  failed=$((failed + 1)); echo "FAIL $* (exit $rc)"
  [ -n "$last" ] && sed 's/^/     | /' "$T/$last.out" | tail -n 12
}
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
failed_with() { [ "$rc" != 0 ] && has "$T/$last.out" "$1"; }
# run NAME CMD...: output in $T/NAME.out (also collected in all.out for the secret check), exit status in rc
run() { last="$1"; shift; "$@" >"$T/$last.out" 2>&1 </dev/null; rc=$?; cat "$T/$last.out" >>"$T/all.out"; }
signs() { grep -c '^RCODESIGN: \[sign\]' "$STUB_LOG"; }
newlog() { cat "$STUB_LOG" >>"$T/stub-all.log"; : >"$STUB_LOG"; }   # a fresh stub log; all of them stay for the end

TEAM=TESTA12345 OTHER=OTHERB6789
MAIN="com.$TEAM.loopkit"
GROUP="group.${MAIN}Group"
export STUB_LOG="$T/stub.log" REAL_OPENSSL REAL_UNAME
REAL_OPENSSL="$(command -v openssl)" REAL_UNAME="$(command -v uname)"
: >"$STUB_LOG"

# --- Loop's entitlements files (read-only from LoopKit/LoopWorkspace main, Loop submodule) --------------------------
WS="$T/LoopWorkspace"
LOOP="$WS/Loop"
ENT_FILES=("Loop/Loop.entitlements" "Loop Intent Extension/Loop Intent Extension.entitlements"
  "Loop Widget Extension/Bootstrap/LoopWidgetExtension.entitlements"
  "Loop Status Extension/Loop Status Extension.entitlements" "WatchApp Extension/WatchApp Extension.entitlements")
for f in "${ENT_FILES[@]}"; do
  mkdir -p "$LOOP/$(dirname "$f")"
  if [ -n "${LOOP_ENTITLEMENTS_DIR:-}" ]; then
    cp "$LOOP_ENTITLEMENTS_DIR/$f" "$LOOP/$f" || { echo "error: no $f in LOOP_ENTITLEMENTS_DIR"; exit 1; }
  else
    sha="${sha:-$(gh api 'repos/LoopKit/LoopWorkspace/contents/Loop?ref=main' --jq .sha)}" \
      || { echo "error: gh could not read LoopKit/LoopWorkspace (set LOOP_ENTITLEMENTS_DIR to test offline)"; exit 1; }
    gh api "repos/LoopKit/Loop/contents/${f// /%20}?ref=$sha" --jq .content | base64 -d >"$LOOP/$f" \
      || { echo "error: could not fetch $f from LoopKit/Loop at $sha"; exit 1; }
  fi
done
grep -q com.apple.developer.healthkit "$LOOP/Loop/Loop.entitlements" || { echo "error: unexpected Loop.entitlements"; exit 1; }
echo "== Loop's entitlements files: LoopKit/Loop ${sha:-from $LOOP_ENTITLEMENTS_DIR}"
# A local LoopWorkspace for build-loop.sh to clone (the entitlements files and an empty workspace)
mkdir -p "$WS/LoopWorkspace.xcworkspace" && : >"$WS/LoopWorkspace.xcworkspace/contents.xcworkspacedata"
git -C "$WS" init -q -b main && git -C "$WS" add -A \
  && git -C "$WS" -c user.name=test -c user.email=test@example.invalid commit -qm "test fixture" || exit 1

# --- a throwaway certificate, its password and synthetic profiles ---------------------------------------------------
umask 077
openssl rand -hex 16 >"$T/pw"
PW="$(cat "$T/pw")"
mkcert() {   # mkcert NAME: $T/NAME.key, .pem, .der
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout "$T/$1.key" -out "$T/$1.pem" \
    -subj "/CN=Throwaway test $1/OU=$TEAM/O=Throwaway test" >/dev/null 2>&1 \
    && openssl x509 -in "$T/$1.pem" -outform DER -out "$T/$1.der"
}
mkcert good && mkcert other || { echo "error: openssl could not make a certificate"; exit 1; }
KEYLINE="$(sed -n 2p "$T/good.key")"   # a line of the private key, for the secret check
S="$T/signing"
mkdir -m 700 "$S" "$S/profiles"
openssl pkcs12 -export -inkey "$T/good.key" -in "$T/good.pem" -name test -out "$S/cert.p12" -passout "file:$T/pw" \
  || { echo "error: openssl could not make cert.p12"; exit 1; }
cp "$T/pw" "$S/cert.password"

cat >"$T/mkprofile.py" <<'EOF'
import datetime, json, plistlib, sys, uuid
out, team, bundle, caps, cert, days = sys.argv[1], sys.argv[2], sys.argv[3], json.loads(sys.argv[4]), sys.argv[5], int(sys.argv[6])
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
ent = {"application-identifier": f"{team}.{bundle}", "com.apple.developer.team-identifier": team,
       "get-task-allow": True, "keychain-access-groups": [f"{team}.*", "com.apple.token"]}
ent.update(caps)
p = {"AppIDName": "Throwaway test", "ApplicationIdentifierPrefix": [team], "CreationDate": now,
     "DeveloperCertificates": [open(cert, "rb").read()], "Entitlements": ent,
     "ExpirationDate": now + datetime.timedelta(days=days), "Name": f"Throwaway test {bundle}", "Platform": ["iOS"],
     "ProvisionedDevices": ["00008110-000A1B2C3D4E5F60"], "TeamIdentifier": [team], "TeamName": "Throwaway test",
     "TimeToLive": days, "UUID": str(uuid.uuid4()).upper(), "Version": 1}
with open(out, "wb") as f:
    plistlib.dump(p, f)
EOF
# profile FILE TEAM BUNDLE_ID CAPS_JSON [CERT_DER] [DAYS]: a plist in a CMS envelope signed with the throwaway key
profile() {
  python3 -I "$T/mkprofile.py" "$T/profile.plist" "$2" "$3" "$4" "${5:-$T/good.der}" "${6:-30}" \
    && openssl smime -sign -binary -nodetach -outform DER -in "$T/profile.plist" -signer "$T/good.pem" \
         -inkey "$T/good.key" -out "$1"
}
APP_CAPS='{"aps-environment":"development","com.apple.developer.healthkit":true,
  "com.apple.developer.healthkit.access":["health-records"],"com.apple.developer.healthkit.background-delivery":true,
  "com.apple.developer.nfc.readersession.formats":["NDEF","TAG"],"com.apple.developer.siri":true,
  "com.apple.developer.usernotifications.time-sensitive":true,"com.apple.security.application-groups":["'"$GROUP"'"]}'
GROUP_CAPS='{"com.apple.security.application-groups":["'"$GROUP"'"]}'
WATCHEXT_CAPS='{"com.apple.developer.healthkit":true,"com.apple.developer.healthkit.access":["health-records"],"com.apple.developer.siri":true}'
# signing_dir NAME [TEAM] [APP_CAPS] [CERT_DER] [DAYS]: $T/NAME with cert.p12, cert.password and six profiles
signing_dir() {
  local d="$T/$1" team="${2:-$TEAM}" app="${3:-$APP_CAPS}" cert="${4:-$T/good.der}" days="${5:-30}"
  rm -rf "$d"; mkdir -m 700 "$d" "$d/profiles"
  cp "$S/cert.p12" "$S/cert.password" "$d/"
  profile "$d/profiles/app.mobileprovision" "$team" "$MAIN" "$app" "$cert" "$days" &&
  profile "$d/profiles/intent.mobileprovision" "$team" "$MAIN.Loop-Intent-Extension" "$GROUP_CAPS" "$cert" "$days" &&
  profile "$d/profiles/widget.mobileprovision" "$team" "$MAIN.LoopWidgetExtension" "$GROUP_CAPS" "$cert" "$days" &&
  profile "$d/profiles/status.mobileprovision" "$team" "$MAIN.statuswidget" "$GROUP_CAPS" "$cert" "$days" &&
  profile "$d/profiles/watch.mobileprovision" "$team" "$MAIN.LoopWatch" '{}' "$cert" "$days" &&
  profile "$d/profiles/watchext.mobileprovision" "$team" "$MAIN.LoopWatch.watchkitextension" "$WATCHEXT_CAPS" "$cert" "$days"
}
signing_dir good || { echo "error: could not make the profiles"; exit 1; }
cp "$T"/good/profiles/* "$S/profiles/"

# --- a fake unsigned Loop.app: Mach-O executables, a framework, a dylib, three extensions, a watch app ---------------
printf 'int main(void) { return 0; }\n' >"$T/m.c" && cc -o "$T/exe" "$T/m.c" || exit 1
printf 'int f(void) { return 1; }\n' >"$T/l.c" && cc -dynamiclib -o "$T/lib.dylib" "$T/l.c" || exit 1
bundle() {   # bundle DIR BUNDLE_ID EXECUTABLE TYPE
  mkdir -p "$1" && cp "$T/exe" "$1/$3" && python3 -I -c 'import plistlib, sys
plistlib.dump({"CFBundleIdentifier": sys.argv[2], "CFBundleExecutable": sys.argv[3], "CFBundlePackageType": sys.argv[4],
  "CFBundleName": sys.argv[3], "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0"}, open(sys.argv[1], "wb"))' \
    "$1/Info.plist" "$2" "$3" "$4"
}
export FIXTURE_APP="$T/fixture/Loop.app"
A="$FIXTURE_APP"
bundle "$A" "$MAIN" Loop APPL
bundle "$A/PlugIns/Loop Intent Extension.appex" "$MAIN.Loop-Intent-Extension" "Loop Intent Extension" 'XPC!'
bundle "$A/PlugIns/LoopWidgetExtension.appex" "$MAIN.LoopWidgetExtension" LoopWidgetExtension 'XPC!'
bundle "$A/PlugIns/Loop Status Extension.appex" "$MAIN.statuswidget" "Loop Status Extension" 'XPC!'
bundle "$A/Watch/LoopWatch.app" "$MAIN.LoopWatch" LoopWatch APPL
bundle "$A/Watch/LoopWatch.app/PlugIns/LoopWatch Extension.appex" "$MAIN.LoopWatch.watchkitextension" "LoopWatch Extension" 'XPC!'
bundle "$A/Frameworks/LoopKit.framework" com.loopkit.LoopKit LoopKit FMWK
cp "$T/lib.dylib" "$A/Frameworks/LoopKit.framework/LoopKit"
cp "$T/lib.dylib" "$A/Frameworks/libswiftFake.dylib"

# --- stand-ins ------------------------------------------------------------------------------------------------------
logargs='printf "%s:" "$NAME" >>"$STUB_LOG"; printf " [%s]" "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"'
cat >"$T/bin/rcodesign" <<EOF
#!/usr/bin/env bash
NAME=RCODESIGN; $logargs
EOF
cat >>"$T/bin/rcodesign" <<'EOF'
case "$1" in
  sign)
    shift; p12="" pwf="" ent=()
    while [ $# -gt 1 ]; do
      case "$1" in
        --entitlements-xml-file) ent=(--entitlements "$2"); shift 2 ;;
        --p12-file) p12="$2"; shift 2 ;;
        --p12-password-file) pwf="$2"; shift 2 ;;
        --team-name|--timestamp-url) shift 2 ;;
        --shallow) shift ;;
        *) echo "rcodesign stand-in: unexpected argument $1" >&2; exit 64 ;;
      esac
    done
    [ -r "$p12" ] && [ -r "$pwf" ] || { echo "rcodesign stand-in: no readable p12 or password file" >&2; exit 1; }
    exec codesign --force --sign - --timestamp=none "${ent[@]}" "$1" ;;
  verify) exec codesign --verify "$2" ;;
esac
exit 64
EOF
cat >"$T/bin/openssl" <<EOF
#!/usr/bin/env bash
NAME=OPENSSL; $logargs
exec "\$REAL_OPENSSL" "\$@"
EOF
cat >"$T/bin/uname" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = -m ] && { echo x86_64; exit 0; }
exec "$REAL_UNAME" "$@"
EOF
cat >"$T/AppRun" <<EOF
#!/usr/bin/env bash
NAME=X86SIM; $logargs
EOF
cat >>"$T/AppRun" <<'EOF'
[ "$1 $2" = "tool xcodebuild" ] || exit 99
prev=""; for a in "$@"; do [ "$prev" = -derivedDataPath ] && dd="$a"; prev="$a"; done
p="$dd/Build/Products/Release-iphoneos"
mkdir -p "$p" && rm -rf "$p/Loop.app" && cp -R "$FIXTURE_APP" "$p/" || exit 1
echo "product: $p/Loop.app"
echo "product: $p/Loop.app/Watch/LoopWatch.app"
echo "** BUILD SUCCEEDED **"
EOF
cat >"$T/bin/docker" <<EOF
#!/usr/bin/env bash
NAME=DOCKER; $logargs
EOF
cat >>"$T/bin/docker" <<'EOF'
case "$1" in
  info) [ "${2:-}" = --format ] && echo "$STUB_DIR"; exit 0 ;;
  build|rm|stop) exit 0 ;;
  run) env >"$STUB_DIR/docker-run.env"; echo container-id; exit 0 ;;
  logs) [ "${2:-}" = -f ] && echo "== (container output)"; exit 0 ;;
  wait) echo 0; exit 0 ;;
  cp) mkdir -p "$3" && printf 'PK fake\n' >"$3/Loop.ipa" && echo "abc1234 test" >"$3/revision.txt"; exit 0 ;;
esac
exit 99
EOF
cat >"$T/bin/fakessh" <<EOF
#!/usr/bin/env bash
NAME=SSH; $logargs
EOF
cat >>"$T/bin/fakessh" <<'EOF'
case "$*" in
  *"uname -m"*) echo x86_64; echo "docker 27.0" ;;
  *build-in-docker.sh*) exit "${STUB_BUILD_RC:-0}" ;;
esac
exit 0
EOF
cat >"$T/bin/rsync" <<EOF
#!/usr/bin/env bash
NAME=RSYNC; $logargs
EOF
cat >>"$T/bin/rsync" <<'EOF'
for a in "$@"; do case "$a" in *:loop-linux-build/out/) src=1 ;; esac; done
for dst; do :; done
[ -n "${src:-}" ] && [ "${STUB_BUILD_RC:-0}" = 0 ] && printf 'PK fake\n' >"$dst/Loop.ipa"
exit 0
EOF
chmod 755 "$T"/bin/* "$T/AppRun"
export PATH="$T/bin:$PATH" STUB_DIR="$T"
printf 'export PATH="$HOME/.local/bin:$PATH"\n' >"$T/home/.loop-linux-env"
# A copy of this project for the scripts that write into it (out/) or must see a SIGNING_DIR inside it
mkdir "$T/proj" && cp -R "$ROOT/." "$T/proj/" && rm -rf "$T/proj/out" "$T/proj/.git"

# Every run starts from an empty environment: nothing from the caller's (a TEAM_ID, say) leaks in.
clean() { env -i PATH="$PATH" HOME="$T/home" TMPDIR="$T/tmp" STUB_LOG="$STUB_LOG" STUB_DIR="$T" \
  FIXTURE_APP="$FIXTURE_APP" REAL_OPENSSL="$REAL_OPENSSL" REAL_UNAME="$REAL_UNAME" SIM="$T/AppRun" "$@"; }

echo "== The opt-in and the inputs"
# (HOME without the setup: the simulator build must stop at the setup check, before any clone)
mkdir -p "$T/nosetup"
run sim-default clean HOME="$T/nosetup" SIM="$T/nosetup/none" "$ROOT/build-loop.sh"
check "simulator stays the default: no device checks, straight to the setup check" \
  eval 'failed_with "the setup is not done yet" && hasnt "$T/$last.out" "DEVICE"'
run bad-target clean BUILD_TARGET=phone "$ROOT/build-loop.sh"
check "BUILD_TARGET must be simulator or device" failed_with 'BUILD_TARGET must be simulator or device (got "phone")'
run no-ack clean BUILD_TARGET=device SIGNING_DIR="$S" TEAM_ID="$TEAM" "$ROOT/build-loop.sh"
check "device build without DEVICE_BUILD_ACK stops" failed_with "BUILD_TARGET=device needs DEVICE_BUILD_ACK=1"
run ack-yes clean BUILD_TARGET=device DEVICE_BUILD_ACK=yes SIGNING_DIR="$S" TEAM_ID="$TEAM" "$ROOT/build-loop.sh"
check "only DEVICE_BUILD_ACK=1 counts" failed_with "needs DEVICE_BUILD_ACK=1"
run no-ack-linux clean BUILD_TARGET=device "$ROOT/run-on-linux.sh"
check "run-on-linux.sh checks the opt-in before the setup" \
  eval 'failed_with "needs DEVICE_BUILD_ACK=1" && hasnt "$T/$last.out" Preflight'
run no-dir clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 TEAM_ID="$TEAM" "$ROOT/build-loop.sh"
check "missing SIGNING_DIR" failed_with "error: set SIGNING_DIR"
check "the warning is printed at the start" has "$T/$last.out" "!! Loop is an automated insulin dosing app"
mkdir -m 700 "$T/empty"
run empty clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$T/empty" "$ROOT/build-loop.sh"
check "missing cert.p12, cert.password, profiles and TEAM_ID, all named" eval 'failed_with "cert.p12 is missing or empty" &&
  has "$T/$last.out" "cert.password is missing or empty" && has "$T/$last.out" "no provisioning profiles" &&
  has "$T/$last.out" "set TEAM_ID"'
signing_dir open && chmod 644 "$T/open/cert.password"
run open clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$T/open" TEAM_ID="$TEAM" "$ROOT/build-loop.sh"
check "a password file others can read is refused" failed_with "cert.password can be read by other users; run: chmod 600"
run team-lower clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID=abcde12345 "$ROOT/build-loop.sh"
check "TEAM_ID: capital letters and digits" failed_with "TEAM_ID must be 10 capital letters and digits"
run team-short clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID=ABC123 "$ROOT/build-loop.sh"
check "TEAM_ID: 10 characters" failed_with "TEAM_ID must be 10 characters (got 6)"
mkdir -m 700 "$T/proj/signing" && cp -R "$S/." "$T/proj/signing/"
run inside clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$T/proj/signing" TEAM_ID="$TEAM" "$T/proj/build-loop.sh"
check "SIGNING_DIR inside the project folder is refused" failed_with "is inside this project's folder"
rm -rf "$T/proj/signing"

echo "== Profiles and entitlements (sign-loop.sh; nothing may be signed when a check fails)"
# sign_case NAME SIGNING_DIR [VAR=VALUE...]
sign_case() {
  local name="$1" dir="$2"; shift 2
  before="$(signs)"
  run "$name" clean DEVICE_BUILD_ACK=1 SIGNING_DIR="$dir" TEAM_ID="$TEAM" LOOP_DIR="$LOOP" "$@" \
    "$ROOT/sign-loop.sh" "$FIXTURE_APP" "$T/$name.ipa"
}
nothing_signed() { [ "$(signs)" = "$before" ] && has "$T/$last.out" "nothing was signed" && [ ! -e "$T/$last.ipa" ]; }
signing_dir wrongteam "$OTHER"
sign_case wrong-team "$T/wrongteam"
check "wrong team: named per target, nothing signed" eval 'failed_with "Loop ($MAIN): profile \"Throwaway test $MAIN\" (app.mobileprovision) is for team $OTHER, but TEAM_ID is $TEAM" && nothing_signed'
signing_dir nohk "$TEAM" "$(python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); d.pop("com.apple.developer.healthkit"); print(json.dumps(d))' "$APP_CAPS")"
sign_case no-healthkit "$T/nohk"
check "profile without HealthKit: target, entitlement and profile named" eval 'failed_with "Loop ($MAIN): entitlement com.apple.developer.healthkit (requested by Loop/Loop.entitlements) is not in profile \"Throwaway test $MAIN\" (app.mobileprovision)" && nothing_signed'
signing_dir badgroup "$TEAM" "${APP_CAPS//$GROUP/group.com.example.other}"
sign_case wrong-group "$T/badgroup"
check "app group not granted by the profile" eval 'failed_with "Loop ($MAIN): entitlement com.apple.security.application-groups = [$GROUP] (requested by Loop/Loop.entitlements) is not allowed by profile" && nothing_signed'
signing_dir nowidget && rm "$T/nowidget/profiles/widget.mobileprovision"
sign_case no-widget-profile "$T/nowidget"
check "a target without a profile" eval 'failed_with "Loop Widget Extension ($MAIN.LoopWidgetExtension): no profile in" && nothing_signed'
signing_dir othercert "$TEAM" "$APP_CAPS" "$T/other.der"
sign_case other-cert "$T/othercert"
check "profiles that do not list cert.p12's certificate" eval 'failed_with "does not list the certificate in cert.p12" && nothing_signed'
signing_dir expired "$TEAM" "$APP_CAPS" "$T/good.der" -1
sign_case expired "$T/expired"
check "expired profiles" eval 'failed_with "expired on" && nothing_signed'
signing_dir wrongpw && printf 'not-the-password\n' >"$T/wrongpw/cert.password"
sign_case wrong-password "$T/wrongpw"
check "a wrong password" eval 'failed_with "cannot open cert.p12 with the password in cert.password" && nothing_signed'
sign_case other-main "$S" MAIN_APP_BUNDLE_IDENTIFIER=com.example.loopkit
check "an app built with another MAIN_APP_BUNDLE_IDENTIFIER" eval 'failed_with "does not start with MAIN_APP_BUNDLE_IDENTIFIER com.example.loopkit" && nothing_signed'
signing_dir wild && rm "$T/wild/profiles/intent.mobileprovision" \
  && profile "$T/wild/profiles/wild.mobileprovision" "$TEAM" "$MAIN.*" "$GROUP_CAPS"
sign_case wildcard "$T/wild"
check "a wildcard profile matches the extension; exact profiles win for the others" eval 'has "$T/$last.out" "Loop Intent Extension ($MAIN.Loop-Intent-Extension): profile \"Throwaway test $MAIN.*\" (wild.mobileprovision)" &&
  has "$T/$last.out" "Loop ($MAIN): profile \"Throwaway test $MAIN\" (app.mobileprovision), Development" && [ "$(signs)" -gt "$before" ]'

echo "== The whole device build (build-loop.sh with the x86sim and rcodesign stand-ins)"
newlog
run device clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID="$TEAM" LOOP_WORKSPACE="$WS" \
  LOOP_BRANCH=main OUT="$T/out" "$ROOT/build-loop.sh"
out="$T/$last.out"
all_targets() {
  local w
  for w in "Loop ($MAIN)" "Loop Intent Extension ($MAIN.Loop-Intent-Extension)" "Loop Widget Extension ($MAIN.LoopWidgetExtension)" \
    "Loop Status Extension ($MAIN.statuswidget)" "WatchApp ($MAIN.LoopWatch)" "WatchApp Extension ($MAIN.LoopWatch.watchkitextension)"; do
    has "$out" "   $w: profile" || return 1
  done
}
check "every target matched to its profile with Loop's entitlements" all_targets
check "the app requests HealthKit, NFC, Siri, push, time-sensitive and the app group" has "$out" \
  "entitlements: aps-environment, com.apple.developer.healthkit, com.apple.developer.healthkit.access, com.apple.developer.healthkit.background-delivery, com.apple.developer.nfc.readersession.formats, com.apple.developer.siri, com.apple.developer.usernotifications.time-sensitive, com.apple.security.application-groups"
check "xcodebuild: Release, generic/platform=iOS, signing off, the team" eval 'grep "^X86SIM:" "$STUB_LOG" | grep -F "[tool] [xcodebuild] [-workspace] [LoopWorkspace.xcworkspace]" | grep -F "[-configuration] [Release] [-destination] [generic/platform=iOS]" | grep -F "[CODE_SIGNING_ALLOWED=NO]" | grep -F "[DEVELOPMENT_TEAM=$TEAM] [LOOP_DEVELOPMENT_TEAM=$TEAM]" | grep -qF "[build]"'
check "the bundle ID goes into LoopConfigOverride.xcconfig, not on the command line (Loop adds .Loop, as the browser build)" eval '! grep "^X86SIM:" "$STUB_LOG" | grep -qF "MAIN_APP_BUNDLE_IDENTIFIER=" &&
  [ "$(grep -cxF "MAIN_APP_BUNDLE_IDENTIFIER = $MAIN" "$T/home/src/LoopWorkspace/LoopConfigOverride.xcconfig")" = 1 ] && has "$out" "MAIN_APP_BUNDLE_IDENTIFIER = $MAIN in LoopConfigOverride.xcconfig"'
check "no signing-summary.md when the checks after signing fail" eval '[ ! -e "$T/out/signing-summary.md" ]'
grep '^RCODESIGN: \[sign\]' "$STUB_LOG" | sed 's/.* \[\([^]]*\)\]$/\1/; s|.*/Payload/||' >"$T/order"
{ head -n 2 "$T/order" | LC_ALL=C sort; tail -n +3 "$T/order"; } >"$T/order.sorted"   # the first two: in folder order
printf '%s\n' "Loop.app/Frameworks/LoopKit.framework" "Loop.app/Frameworks/libswiftFake.dylib" \
  "Loop.app/Watch/LoopWatch.app/PlugIns/LoopWatch Extension.appex" "Loop.app/PlugIns/Loop Intent Extension.appex" \
  "Loop.app/PlugIns/Loop Status Extension.appex" "Loop.app/PlugIns/LoopWidgetExtension.appex" \
  "Loop.app/Watch/LoopWatch.app" "Loop.app" >"$T/order.want"
diff "$T/order.want" "$T/order.sorted" >"$T/order.out"; last=order
check "signed inside-out: frameworks, the watch extension, extensions, the watch app, the app last" [ ! -s "$T/order.out" ]
last=device
check "every rcodesign call gets the password as a file, the team, --shallow" eval '! grep "^RCODESIGN: \[sign\]" "$STUB_LOG" | grep -vF "[--p12-password-file] [" | grep -q . && ! grep "^RCODESIGN: \[sign\]" "$STUB_LOG" | grep -vF "[--team-name] [$TEAM]" | grep -q . && ! grep "^RCODESIGN: \[sign\]" "$STUB_LOG" | grep -vF "[--shallow]" | grep -q .'
check "the signature's entitlements are read back and printed" eval 'has "$out" "signature: identifier $MAIN, team none, ad hoc" && has "$out" "     com.apple.developer.healthkit = true" && has "$out" "     application-identifier = $TEAM.$MAIN" && has "$out" "     com.apple.security.application-groups = [$GROUP]"'
check "the embedded profiles are read back and printed" has "$out" "embedded profile: \"Throwaway test $MAIN.LoopWatch.watchkitextension\" (watchext.mobileprovision)"
check "entitlements and embedded profiles match the plan" eval 'hasnt "$out" "differ from the planned" && hasnt "$out" "is not the planned profile" && hasnt "$out" "not signed"'
check "an ad hoc signature (no certificate, no team) is rejected and no .ipa is kept" eval 'failed_with "LoopKit.framework: signed ad hoc (no certificate)" && has "$out" "Loop: team in the signature is none, not $TEAM" && has "$out" "no .ipa was kept" && [ ! -e "$T/out/Loop.ipa" ] && [ -s "$T/out/build.log" ] && [ -s "$T/out/revision.txt" ]'
# verify's certificate check, on a CMS signature that does carry the certificate: a profile's envelope
run cms python3 -I -B -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("loop_signing", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
sys.exit(0 if open(sys.argv[3], "rb").read() in m.cms_certificates(open(sys.argv[2], "rb").read()) else 1)' \
  "$ROOT/tools/loop-signing.py" "$S/profiles/app.mobileprovision" "$T/good.der"
check "verify finds cert.p12's certificate in a CMS signature made with its key" [ "$rc" = 0 ]

echo "== Docker (build-in-docker.sh with a docker stand-in)"
newlog; : >"$T/Xcode.xip"
run docker clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID="$TEAM" XCODE_SRC="$T/Xcode.xip" \
  "$T/proj/build-in-docker.sh"
check "the run succeeds with out/Loop.ipa and the warning at start and end" eval '[ "$rc" = 0 ] && has "$T/$last.out" "Done: $T/proj/out/Loop.ipa" && has "$T/$last.out" "!! DEVICE BUILD: this makes" && has "$T/$last.out" "!! DEVICE BUILD finished"'
check "SIGNING_DIR is mounted read-only at /run/signing" has "$STUB_LOG" "[--mount] [type=bind,src=$S,dst=/run/signing,readonly]"
check "container variables: only names and paths, no secret" eval 'grep "^DOCKER: \[run\]" "$STUB_LOG" | grep -F "[-e] [SIGNING_DIR=/run/signing]" | grep -F "[-e] [TEAM_ID]" | grep -F "[-e] [DEVICE_BUILD_ACK]" | grep -qF "[-e] [BUILD_ONLY=1]" && hasnt "$T/docker-run.env" "$PW" && hasnt "$T/docker-run.env" "SIGNING_P12"'
newlog
run docker-noack clean BUILD_TARGET=device SIGNING_DIR="$S" TEAM_ID="$TEAM" XCODE_SRC="$T/Xcode.xip" "$T/proj/build-in-docker.sh"
check "no container without the opt-in" eval 'failed_with "needs DEVICE_BUILD_ACK=1" && ! grep -q "^DOCKER: \[run\]" "$STUB_LOG"'

echo "== Build server (build-on-server.sh with ssh and rsync stand-ins)"
mkdir -p "$T/Xcode.app"
newlog
run server clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID="$TEAM" XCODE_APP="$T/Xcode.app" \
  SSH="$T/bin/fakessh" "$T/proj/build-on-server.sh" test@server
check "the signing files go to the server 0700/0600 and the build gets their path" eval '[ "$rc" = 0 ] &&
  has "$STUB_LOG" "[--chmod=D700,F600] [-e] [$T/bin/fakessh] [$S/] [test@server:.loop-linux-signing/]" &&
  grep "^SSH:" "$STUB_LOG" | grep -F build-in-docker.sh | grep -F "BUILD_TARGET=device DEVICE_BUILD_ACK=1" | grep -qF "SIGNING_DIR=\"\$HOME/.loop-linux-signing\""'
check "they are deleted from the server at the end" eval '[ "$(grep "^SSH:" "$STUB_LOG" | tail -1)" = "SSH: [test@server] [rm -rf ~/.loop-linux-signing]" ] && has "$T/$last.out" "Done: $T/proj/out/Loop.ipa"'
newlog
run server-fail clean BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID="$TEAM" XCODE_APP="$T/Xcode.app" \
  SSH="$T/bin/fakessh" STUB_BUILD_RC=3 "$T/proj/build-on-server.sh" test@server
check "also deleted when the build fails" eval '[ "$rc" = 3 ] && [ "$(grep "^SSH:" "$STUB_LOG" | tail -1)" = "SSH: [test@server] [rm -rf ~/.loop-linux-signing]" ]'

echo "== GitHub Actions: the step that decodes the secrets"
python3 -I - "$ROOT/.github/workflows/build-loop.yml" >"$T/decode.sh" <<'EOF'
import sys
lines, out, ind = open(sys.argv[1]).read().splitlines(), [], None
for i, l in enumerate(lines):
    if l.strip() == "- name: Decode the signing secrets":
        j = next(k for k in range(i, len(lines)) if lines[k].strip() == "run: |")
        for l2 in lines[j + 1:]:
            if l2.strip() and ind is None:
                ind = len(l2) - len(l2.lstrip())
            if l2.strip() and len(l2) - len(l2.lstrip()) < ind:
                break
            out.append(l2[ind:] if l2.strip() else "")
        break
print("\n".join(out))
EOF
mkdir -p "$T/runner" "$T/tarsrc/nested" && cp "$S"/profiles/*.mobileprovision "$T/tarsrc/nested/" && echo x >"$T/tarsrc/README"
P12_B64="$(base64 <"$S/cert.p12" | tr -d '\n')"
TAR_B64="$(tar -cJf - -C "$T/tarsrc" . | base64 | tr -d '\n')"
last=decode
clean RUNNER_TEMP="$T/runner" GITHUB_ENV="$T/runner/env" SIGNING_P12_BASE64="$P12_B64" SIGNING_P12_PASSWORD="$PW" \
  SIGNING_PROFILES_TAR_BASE64="$TAR_B64" TEAM_ID="$TEAM" bash "$T/decode.sh" >"$T/decode.out" 2>&1; rc=$?
R="$T/runner/signing"
check "decoded into a 0700 folder: the same cert.p12, the password, only the profiles, all 0600" eval '[ "$rc" = 0 ] &&
  cmp -s "$R/cert.p12" "$S/cert.p12" && [ "$(cat "$R/cert.password")" = "$PW" ] && [ "$(ls "$R/profiles" | wc -l)" -eq 6 ] &&
  [ "$(ls "$R")" = "$(printf "cert.p12\ncert.password\nprofiles")" ] && [ "$(ls -ld "$R" | cut -c1-10)" = drwx------ ] &&
  [ -z "$(find "$R" -type f ! -perm 600)" ] && grep -qxF "SIGNING_DIR=$R" "$T/runner/env"'
check "the password is printed only to mask it (::add-mask::, which the runner hides)" eval '! grep -vF "::add-mask::" "$T/decode.out" | grep -qF "$PW" && has "$T/decode.out" "::add-mask::"'
clean RUNNER_TEMP="$T/runner" GITHUB_ENV="$T/runner/env" SIGNING_P12_BASE64="$P12_B64" bash "$T/decode.sh" >"$T/decode.out" 2>&1; rc=$?
check "missing secrets are named" eval '[ "$rc" != 0 ] && has "$T/decode.out" "needs these repository secrets: SIGNING_P12_PASSWORD SIGNING_PROFILES_TAR_BASE64 TEAM_ID"'

echo "== Secrets"
last=""
check "the password is in no output" hasnt "$T/all.out" "$PW"
newlog
check "the password is in no argument list (rcodesign, openssl, x86sim, docker, ssh, rsync)" hasnt "$T/stub-all.log" "$PW"
check "openssl and rcodesign get the password file's path instead" eval 'grep -q "^OPENSSL:.*\[file:.*/cert.password\]" "$T/stub-all.log" &&
  grep -q "^RCODESIGN:.*\[--p12-password-file\] \[.*/cert.password\]" "$T/stub-all.log"'
check "the private key is in no output or argument list" eval 'hasnt "$T/all.out" "$KEYLINE" && hasnt "$T/stub-all.log" "$KEYLINE"'

echo; echo "passed $pass, failed $failed"
[ "$failed" = 0 ]
