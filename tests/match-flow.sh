#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034 # checks are single-quoted on purpose (check ... eval '...' expands them later)
# Tests signed builds with the Loop browser-build secrets (workflow input signing_secrets = loop-browser-build) without
# Apple, GitHub or fastlane, and without any real secret:
# - fake secrets (random values, a throwaway API key) with LoopWorkspace's names;
# - stand-ins that log their arguments: fastlane (copies a throwaway certificate, its key and App Store profiles to
#   match's output_path, as match would), gh (Match-Secrets' visibility) and openssl (runs the real one).
# Checks: missing or malformed secrets are named (never shown) with the LoopDocs link; the SIGNING_DIR layout and
# permissions; fastlane's environment (git's authorization, the bundle IDs, read-only); cleanup of match's work folder,
# of a failed fetch, and the workflow's clean-up step; that no secret is in any output (except GitHub's ::add-mask::
# lines) or argument list; that App Store profiles with a distribution certificate pass tools/loop-signing.py's checks
# (team, bundle IDs with Loop's ".Loop", entitlements, expiry, certificate kind) with the summary; the workflow step
# that keeps or deletes Loop.ipa; the workflow's conditions and the fastlane pin.
#   tests/match-flow.sh        (Linux or a Mac: needs bash, openssl, python3, base64; KEEP=1 keeps its temporary folder)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
for t in openssl python3 base64 find; do
  command -v "$t" >/dev/null || { echo "skip: $t is not installed"; exit 2; }
done
T="$(mktemp -d)"
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin" "$T/home" "$T/tmp"
pass=0 failed=0 rc=0 last=""
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() {
  failed=$((failed + 1)); echo "FAIL $* (exit $rc)"
  [ -n "$last" ] && [ -f "$T/$last.out" ] && sed 's/^/     | /' "$T/$last.out" | tail -n 12
}
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
failed_with() { [ "$rc" != 0 ] && has "$T/$last.out" "$1"; }
export STUB_LOG="$T/stub.log" STUB_DIR="$T" REAL_OPENSSL
REAL_OPENSSL="$(command -v openssl)"
: >"$STUB_LOG"
umask 077

# --- fake secrets ---------------------------------------------------------------------------------------------------
TEAM=TESTA12345 OWNER=someone
APPID="com.$TEAM.loopkit.Loop"
GROUP="group.${APPID}Group"
"$REAL_OPENSSL" genrsa 2048 2>/dev/null | "$REAL_OPENSSL" pkcs8 -topk8 -nocrypt >"$T/apikey.p8" || exit 1
API_KEY="$(cat "$T/apikey.p8")"
API_KEY_LINE="$(sed -n 2p "$T/apikey.p8")"
PAT="ghp_$("$REAL_OPENSSL" rand -hex 18)"
MATCH_PW="$("$REAL_OPENSSL" rand -hex 12)"
KEY_ID="$("$REAL_OPENSSL" rand -hex 5 | tr a-f A-F)"
ISSUER="$(python3 -I -c 'import uuid; print(uuid.uuid4())')"
AUTH="$(printf '%s:%s' "$OWNER" "$PAT" | base64 | tr -d '\n')"
SECRET_ENV=(TEAMID="$TEAM" FASTLANE_KEY_ID="$KEY_ID" FASTLANE_ISSUER_ID="$ISSUER" FASTLANE_KEY="$API_KEY" GH_PAT="$PAT"
  MATCH_PASSWORD="$MATCH_PW")

# --- what match would give: a distribution certificate, its key (as <id>.p12) and App Store profiles ----------------
mkcert() {   # mkcert NAME "COMMON NAME": $T/NAME.key, .pem, .der
  "$REAL_OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 30 -keyout "$T/$1.key" -out "$T/$1.pem" \
    -subj "/CN=$2/OU=$TEAM/O=Throwaway test/C=US" >/dev/null 2>&1 \
    && "$REAL_OPENSSL" x509 -in "$T/$1.pem" -outform DER -out "$T/$1.der"
}
for c in "dist|Apple Distribution: Throwaway test ($TEAM)" "devel|Apple Development: Throwaway test ($TEAM)" \
  "other|Apple Distribution: Someone else ($TEAM)"; do
  mkcert "${c%%|*}" "${c#*|}" || { echo "error: openssl could not make a certificate"; exit 1; }
done
MATCH_KEY_LINE="$(sed -n 2p "$T/dist.key")"
cat >"$T/mkprofile.py" <<'EOF'
import datetime, json, plistlib, sys, uuid
out, team, bundle, caps, cert, days, kind = sys.argv[1], sys.argv[2], sys.argv[3], json.loads(sys.argv[4]), sys.argv[5], int(sys.argv[6]), sys.argv[7]
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
ent = {"application-identifier": f"{team}.{bundle}", "com.apple.developer.team-identifier": team,
       "keychain-access-groups": [f"{team}.*", "com.apple.token"]}
if kind == "appstore":   # as Apple makes them: no devices, get-task-allow false, beta-reports-active
    ent.update({"get-task-allow": False, "beta-reports-active": True})
else:
    ent["get-task-allow"] = True
ent.update(caps)
p = {"AppIDName": "Throwaway test", "ApplicationIdentifierPrefix": [team], "CreationDate": now,
     "DeveloperCertificates": [open(cert, "rb").read()], "Entitlements": ent,
     "ExpirationDate": now + datetime.timedelta(days=days), "Name": f"match AppStore {bundle}", "Platform": ["iOS"],
     "TeamIdentifier": [team], "TeamName": "Throwaway test", "TimeToLive": days, "UUID": str(uuid.uuid4()).upper(),
     "Version": 1}
if kind != "appstore":
    p["ProvisionedDevices"] = ["00008110-000A1B2C3D4E5F60"]
    p["Name"] = f"Development {bundle}"
with open(out, "wb") as f:
    plistlib.dump(p, f)
EOF
# profile FILE BUNDLE_ID CAPS_JSON [CERT_DER] [DAYS] [TEAM] [KIND]: a plist in a CMS envelope signed with a throwaway key
profile() {
  python3 -I "$T/mkprofile.py" "$T/profile.plist" "${6:-$TEAM}" "$2" "$3" "${4:-$T/dist.der}" "${5:-30}" "${7:-appstore}" \
    && "$REAL_OPENSSL" smime -sign -binary -nodetach -outform DER -in "$T/profile.plist" -signer "$T/dist.pem" \
         -inkey "$T/dist.key" -out "$1"
}
APP_CAPS='{"aps-environment":"production","com.apple.developer.healthkit":true,
  "com.apple.developer.healthkit.access":["health-records"],"com.apple.developer.healthkit.background-delivery":true,
  "com.apple.developer.nfc.readersession.formats":["NDEF","TAG"],"com.apple.developer.siri":true,
  "com.apple.developer.usernotifications.time-sensitive":true,"com.apple.security.application-groups":["'"$GROUP"'"]}'
GROUP_CAPS='{"com.apple.security.application-groups":["'"$GROUP"'"]}'
WATCHEXT_CAPS='{"com.apple.developer.healthkit":true,"com.apple.developer.healthkit.access":["health-records"],"com.apple.developer.siri":true}'
# match_src NAME [CERT] [APP_CAPS] [DAYS] [TEAM] [KIND]: $T/NAME as match's output_path would hold it, for the six IDs
match_src() {
  local d="$T/$1" cert="${2:-dist}" app="${3:-$APP_CAPS}" days="${4:-30}" team="${5:-$TEAM}" kind="${6:-appstore}"
  rm -rf "$d"; mkdir -p "$d"
  cp "$T/$cert.der" "$d/TESTCERT01.cer"
  "$REAL_OPENSSL" rsa -in "$T/$cert.key" -out "$d/TESTCERT01.p12" 2>/dev/null   # a PEM key, as fastlane's cert writes it
  profile "$d/AppStore_$APPID.mobileprovision" "$APPID" "$app" "$T/$cert.der" "$days" "$team" "$kind" &&
  profile "$d/AppStore_$APPID.statuswidget.mobileprovision" "$APPID.statuswidget" "$GROUP_CAPS" "$T/$cert.der" "$days" "$team" "$kind" &&
  profile "$d/AppStore_$APPID.LoopWatch.watchkitextension.mobileprovision" "$APPID.LoopWatch.watchkitextension" "$WATCHEXT_CAPS" "$T/$cert.der" "$days" "$team" "$kind" &&
  profile "$d/AppStore_$APPID.LoopWatch.mobileprovision" "$APPID.LoopWatch" '{}' "$T/$cert.der" "$days" "$team" "$kind" &&
  profile "$d/AppStore_$APPID.Loop-Intent-Extension.mobileprovision" "$APPID.Loop-Intent-Extension" "$GROUP_CAPS" "$T/$cert.der" "$days" "$team" "$kind" &&
  profile "$d/AppStore_$APPID.LoopWidgetExtension.mobileprovision" "$APPID.LoopWidgetExtension" "$GROUP_CAPS" "$T/$cert.der" "$days" "$team" "$kind"
}
match_src matchsrc || { echo "error: could not make the profiles"; exit 1; }

# --- stand-ins ------------------------------------------------------------------------------------------------------
logargs='printf "%s:" "$NAME" >>"$STUB_LOG"; printf " [%s]" "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"'
cat >"$T/bin/fastlane" <<EOF
#!/usr/bin/env bash
NAME=FASTLANE; $logargs
EOF
cat >>"$T/bin/fastlane" <<'EOF'
# For the test only (0600, not a log): what fastlane got in its environment
{ for v in HOME TMPDIR CI GIT_TERMINAL_PROMPT GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 LLB_MATCH_GIT_URL \
    LLB_APP_IDENTIFIERS LLB_MATCH_OUTPUT TEAMID FASTLANE_KEY_ID FASTLANE_ISSUER_ID MATCH_PASSWORD GH_PAT GH_TOKEN; do
    printf '%s=%s\n' "$v" "${!v-<unset>}"
  done
  [ -n "${FASTLANE_KEY:-}" ] && echo "FASTLANE_KEY=<set>"
} >"$STUB_DIR/fastlane.env"
[ "$*" = loop_linux_signing ] || { echo "fastlane stand-in: unexpected arguments" >&2; exit 64; }
grep -q 'readonly: true' fastlane/Fastfile 2>/dev/null || { echo "fastlane stand-in: no read-only Fastfile here" >&2; exit 65; }
echo "[stand-in] match: type appstore, readonly"
: >"$TMPDIR/match-clone-leftover"   # as match's clone would leave: must be gone afterwards
if [ "${STUB_MATCH_FAIL:-0}" = 1 ]; then
  echo "[!] Couldn't decrypt the repo, please make sure you enter the right password!"
  exit 1
fi
cp -R "$STUB_MATCH_SRC/." "$LLB_MATCH_OUTPUT/"
EOF
cat >"$T/bin/gh" <<EOF
#!/usr/bin/env bash
NAME=GH; $logargs
EOF
cat >>"$T/bin/gh" <<'EOF'
[ "${GH_TOKEN:-}" = "$(cat "$STUB_DIR/pat")" ] && echo yes >"$STUB_DIR/gh-token-ok" || echo no >"$STUB_DIR/gh-token-ok"
[ "${STUB_GH_FAIL:-0}" = 1 ] && { echo "GraphQL: Could not resolve to a Repository with the name '$3'." >&2; exit 1; }
echo "${STUB_VIS:-PRIVATE}"
EOF
cat >"$T/bin/openssl" <<EOF
#!/usr/bin/env bash
NAME=OPENSSL; $logargs
exec "\$REAL_OPENSSL" "\$@"
EOF
chmod 755 "$T"/bin/*
printf '%s' "$PAT" >"$T/pat"

R="$T/runner"   # RUNNER_TEMP
# run NAME [VAR=value ...] -- COMMAND...: an empty environment plus the given variables; output in $T/NAME.out (also
# collected in all.out for the secret check), exit status in rc
run() {
  local name="$1"; shift
  local vars=()
  last="$name"
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  env -i PATH="$T/bin:$PATH" HOME="$T/home" TMPDIR="$T/tmp" STUB_LOG="$STUB_LOG" STUB_DIR="$T" \
    REAL_OPENSSL="$REAL_OPENSSL" RUNNER_TEMP="$R" GITHUB_ENV="$T/github-env" GITHUB_REPOSITORY_OWNER="$OWNER" \
    FASTLANE="$T/bin/fastlane" GH="$T/bin/gh" STUB_MATCH_SRC="$T/matchsrc" ${vars[@]+"${vars[@]}"} "$@" \
    </dev/null >"$T/$name.out" 2>&1
  rc=$?
  cat "$T/$name.out" >>"$T/all.out"
}
MS="$ROOT/.github/scripts/match-signing.sh"
without() {   # without NAME: env_wo = SECRET_ENV without NAME
  local v; env_wo=()
  for v in "${SECRET_ENV[@]}"; do [ "${v%%=*}" = "$1" ] || env_wo+=("$v"); done
}
newlog() { cat "$STUB_LOG" >>"$T/stub-all.log"; : >"$STUB_LOG"; }   # a fresh stub log; all of them stay for the end

echo "== The secrets (match-signing.sh check)"
run check-ok "${SECRET_ENV[@]}" -- "$MS" check
check "all six set: passes, values hidden" eval '[ "$rc" = 0 ] && has "$T/$last.out" "The six browser-build secrets are set (values hidden)."'
check "each value is masked first (::add-mask::), the API key line by line" eval 'has "$T/$last.out" "::add-mask::$PAT" &&
  has "$T/$last.out" "::add-mask::$MATCH_PW" && has "$T/$last.out" "::add-mask::$API_KEY_LINE" && has "$T/$last.out" "::add-mask::$ISSUER"'
for s in TEAMID FASTLANE_KEY_ID FASTLANE_ISSUER_ID FASTLANE_KEY GH_PAT MATCH_PASSWORD; do
  without "$s"
  run "missing-$s" "${env_wo[@]}" -- "$MS" check
  check "missing $s: named, with what it is, the LoopDocs secrets page and the run stops" eval 'failed_with "::error::The secret $s is not set:" &&
    has "$T/$last.out" "Missing: $s." && has "$T/$last.out" "https://loopkit.github.io/loopdocs/browser/secrets/" &&
    has "$T/$last.out" "LoopWorkspace'"'"'s fastlane/testflight.md"'
done
run missing-all -- "$MS" check
check "all missing: all six named in one message" failed_with "Missing: TEAMID FASTLANE_KEY_ID FASTLANE_ISSUER_ID FASTLANE_KEY GH_PAT MATCH_PASSWORD."
run team-bad "${SECRET_ENV[@]}" TEAMID=abcde12345 -- "$MS" check
check "a malformed TEAMID: said so, its value not shown" eval 'failed_with "The secret TEAMID is set but is not 10 capital letters and digits" &&
  ! grep -vF "::add-mask::" "$T/$last.out" | grep -qF abcde12345'
run key-bad "${SECRET_ENV[@]}" FASTLANE_KEY=not-a-key -- "$MS" check
check "a FASTLANE_KEY that is not a .p8 key" failed_with "The secret FASTLANE_KEY is set but is not a private key"
run main-other "${SECRET_ENV[@]}" MAIN_APP_BUNDLE_IDENTIFIER=com.example.loop -- "$MS" check
check "another MAIN_APP_BUNDLE_IDENTIFIER is refused (Match-Secrets only has the browser build's IDs)" failed_with "MAIN_APP_BUNDLE_IDENTIFIER is set to another value than com.<TEAMID>.loopkit"
run main-same "${SECRET_ENV[@]}" MAIN_APP_BUNDLE_IDENTIFIER="com.$TEAM.loopkit" -- "$MS" check
check "MAIN_APP_BUNDLE_IDENTIFIER com.<TEAMID>.loopkit is fine" [ "$rc" = 0 ]

echo "== Fetch (match-signing.sh fetch, fastlane stand-in)"
S="$R/signing"
mkdir -p "$R"
newlog; : >"$T/github-env"
run fetch "${SECRET_ENV[@]}" -- "$MS" fetch
out="$T/$last.out"
CERT_PW="$(cat "$S/cert.password" 2>/dev/null)"
check "fetch succeeds and says what it made, without values" eval '[ "$rc" = 0 ] && grep "cert.p12: " "$out" | grep -qF "Apple Distribution: Throwaway test" &&
  has "$out" "cert.password: a new random password (hidden)" && has "$out" "profiles: 6 (AppStore_$APPID.Loop-Intent-Extension.mobileprovision, "'
check "SIGNING_DIR holds exactly cert.p12, cert.password and profiles/" eval '[ "$(ls "$S" | tr "\n" " ")" = "cert.p12 cert.password profiles " ]'
check "SIGNING_DIR and profiles/ are 0700, every file 0600" eval '[ "$(ls -ld "$S" | cut -c1-10)" = drwx------ ] &&
  [ "$(ls -ld "$S/profiles" | cut -c1-10)" = drwx------ ] && [ -z "$(find "$S" -type f ! -perm 600)" ]'
check "the six profiles of the browser build" eval '[ "$(ls "$S/profiles" | wc -l | tr -d " ")" = 6 ] && [ -f "$S/profiles/AppStore_$APPID.mobileprovision" ] && [ -f "$S/profiles/AppStore_$APPID.LoopWidgetExtension.mobileprovision" ]'
"$REAL_OPENSSL" pkcs12 -in "$S/cert.p12" -passin "file:$S/cert.password" -nokeys -clcerts 2>/dev/null \
  | "$REAL_OPENSSL" x509 -outform DER -out "$T/p12cert.der" 2>/dev/null
"$REAL_OPENSSL" pkcs12 -in "$S/cert.p12" -passin "file:$S/cert.password" -nocerts -nodes 2>/dev/null \
  | "$REAL_OPENSSL" pkey -pubout >"$T/p12pub.pem" 2>/dev/null
"$REAL_OPENSSL" x509 -in "$T/dist.pem" -noout -pubkey >"$T/distpub.pem"
check "cert.p12 opens with cert.password and holds match's certificate and its private key" eval 'cmp -s "$T/p12cert.der" "$T/dist.der" && cmp -s "$T/p12pub.pem" "$T/distpub.pem"'
check "cert.password is a new random password (64 hex digits), not MATCH_PASSWORD" eval '[[ "$CERT_PW" =~ ^[0-9a-f]{64}$ ]] && [ "$CERT_PW" != "$MATCH_PW" ] && has "$out" "::add-mask::$CERT_PW"'
check "SIGNING_DIR is passed to the next steps" grep -qxF "SIGNING_DIR=$S" "$T/github-env"
check "match's work folder (its clone, the plain key) is deleted" eval '[ ! -e "$R/match" ]'
E="$T/fastlane.env"
check "fastlane: only the lane as argument, run read-only from the Fastfile here" eval 'grep "^FASTLANE:" "$STUB_LOG" | grep -qxF "FASTLANE: [loop_linux_signing]" && grep -qF "readonly: true" "$ROOT/.github/match/Fastfile"'
check "fastlane: git's authorization as git configuration in the environment, as LoopWorkspace's (owner:GH_PAT, base64)" eval 'grep -qxF "GIT_CONFIG_COUNT=1" "$E" &&
  grep -qxF "GIT_CONFIG_KEY_0=http.https://github.com/.extraheader" "$E" && grep -qxF "GIT_CONFIG_VALUE_0=AUTHORIZATION: basic $AUTH" "$E" && grep -qxF "GIT_TERMINAL_PROMPT=0" "$E"'
check "fastlane: Match-Secrets of the repository owner, and the six bundle IDs of LoopWorkspace's Fastfile" eval 'grep -qxF "LLB_MATCH_GIT_URL=https://github.com/$OWNER/Match-Secrets.git" "$E" &&
  grep -qxF "LLB_APP_IDENTIFIERS=$APPID,$APPID.statuswidget,$APPID.LoopWatch.watchkitextension,$APPID.LoopWatch,$APPID.Loop-Intent-Extension,$APPID.LoopWidgetExtension" "$E"'
check "fastlane: the secrets it needs, not GH_PAT; HOME and TMPDIR in the work folder (deleted)" eval 'grep -qxF "MATCH_PASSWORD=$MATCH_PW" "$E" &&
  grep -qxF "FASTLANE_KEY=<set>" "$E" && grep -qxF "TEAMID=$TEAM" "$E" && grep -qxF "GH_PAT=<unset>" "$E" && grep -qxF "GH_TOKEN=<unset>" "$E" &&
  grep -qxF "HOME=$R/match/home" "$E" && grep -qxF "TMPDIR=$R/match/tmp" "$E"'
check "gh checks Match-Secrets with GH_PAT in its environment" eval 'grep "^GH:" "$STUB_LOG" | grep -qF "[repo] [view] [$OWNER/Match-Secrets] [--json] [visibility]" && [ "$(cat "$T/gh-token-ok")" = yes ]'
cp -R "$S" "$T/fetched-signing"   # for the checks with loop-signing.py below

: >"$T/github-env"
run fetch-repo "${SECRET_ENV[@]}" MATCH_SECRETS_REPO=some-org/Match-Secrets -- "$MS" fetch
check "MATCH_SECRETS_REPO: another owner's Match-Secrets" eval '[ "$rc" = 0 ] && grep -qxF "LLB_MATCH_GIT_URL=https://github.com/some-org/Match-Secrets.git" "$E"'
rm -rf "$S"; : >"$T/github-env"; newlog
run fetch-fail "${SECRET_ENV[@]}" STUB_MATCH_FAIL=1 -- "$MS" fetch
check "match fails: a clear error, read-only so nothing changed; no SIGNING_DIR, no work folder left" eval 'failed_with "::error::fastlane match could not fetch the certificate and profiles from $OWNER/Match-Secrets" &&
  has "$T/$last.out" "MATCH_PASSWORD is not the password" && has "$T/$last.out" "3. Create Certificates" && [ ! -e "$S" ] && [ ! -e "$R/match" ] && [ ! -s "$T/github-env" ]'
newlog
run public "${SECRET_ENV[@]}" STUB_VIS=PUBLIC -- "$MS" fetch
check "a public Match-Secrets is refused before fastlane runs" eval 'failed_with "is not private (visibility: PUBLIC)" && ! grep -q "^FASTLANE:" "$STUB_LOG" && [ ! -e "$S" ] && [ ! -e "$R/match" ]'
run no-repo "${SECRET_ENV[@]}" STUB_GH_FAIL=1 -- "$MS" fetch
check "Match-Secrets not readable: says what to do (LoopWorkspace, GH_PAT scope, MATCH_SECRETS_REPO)" eval 'failed_with "Could not read the repository $OWNER/Match-Secrets with the GH_PAT secret" && has "$T/$last.out" "MATCH_SECRETS_REPO" && ! grep -q "^FASTLANE:" "$STUB_LOG"'
without MATCH_PASSWORD
newlog
run fetch-missing "${env_wo[@]}" -- "$MS" fetch
check "fetch with a secret missing: stops before gh and fastlane" eval 'failed_with "Missing: MATCH_PASSWORD." && ! grep -q "^FASTLANE:" "$STUB_LOG" && ! grep -q "^GH:" "$STUB_LOG"'
cp -R "$T/matchsrc" "$T/matchsrc-p12" && "$REAL_OPENSSL" pkcs12 -export -nocerts -inkey "$T/dist.key" -passout pass: -out "$T/matchsrc-p12/TESTCERT01.p12"
run fetch-p12 "${SECRET_ENV[@]}" STUB_MATCH_SRC="$T/matchsrc-p12" -- "$MS" fetch
check "a key kept as PKCS#12 without a password works too" eval '[ "$rc" = 0 ] && [ -s "$S/cert.p12" ]'
cp -R "$T/matchsrc" "$T/matchsrc-wrongkey" && "$REAL_OPENSSL" rsa -in "$T/other.key" -out "$T/matchsrc-wrongkey/TESTCERT01.p12" 2>/dev/null
rm -rf "$S"
run fetch-wrongkey "${SECRET_ENV[@]}" STUB_MATCH_SRC="$T/matchsrc-wrongkey" -- "$MS" fetch
check "a key that does not belong to the certificate: refused, nothing left" eval 'failed_with "private key does not belong to its certificate" && [ ! -e "$S" ] && [ ! -e "$R/match" ]'

echo "== The workflow's steps"
# step_script "STEP NAME": the run: | script of that step in build-loop.yml, as $T/step.sh
step_script() {
  python3 -I - "$ROOT/.github/workflows/build-loop.yml" "$1" >"$T/step.sh" <<'EOF'
import sys
lines, out, ind = open(sys.argv[1]).read().splitlines(), [], None
for i, l in enumerate(lines):
    if l.strip() == "- name: " + sys.argv[2]:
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
}
# step_field "STEP NAME" FIELD: that key's value in the step (if, run, ...), as one line
step_field() {
  python3 -I - "$ROOT/.github/workflows/build-loop.yml" "$1" "$2" <<'EOF'
import sys
lines = open(sys.argv[1]).read().splitlines()
i = next(k for k, l in enumerate(lines) if l.strip() == "- name: " + sys.argv[2])
for l in lines[i + 1:]:
    if l.strip().startswith("- name:"):
        break
    if l.strip().startswith(sys.argv[3] + ":"):
        print(l.strip()[len(sys.argv[3]) + 1:].strip())
        break
EOF
}
WF="$ROOT/.github/workflows/build-loop.yml"
GATE="env.BUILD_TARGET == 'device' && inputs.device_build_ack && env.SIGNING_SECRETS == 'loop-browser-build'"
last=""
for st in "Loop browser-build secrets present?" "Install fastlane (pinned)" "Fetch the signing files with fastlane match (read-only)"; do
  check "\"$st\" runs only for a signed build with the opt-in and the browser-build secrets" [ "$(step_field "$st" if)" = "$GATE" ]
done
check "\"Decode the signing secrets\" only with signing_secrets signing-files and the opt-in" [ "$(step_field "Decode the signing secrets" if)" = "env.BUILD_TARGET == 'device' && inputs.device_build_ack && env.SIGNING_SECRETS == 'signing-files'" ]
check "fastlane is pinned to LoopWorkspace's version (Gemfile.lock 2.240.1)" eval 'grep -qF "FASTLANE_VERSION: '"'"'2.240.1'"'"'" "$WF" && grep -qF "gem install fastlane --version \"\$FASTLANE_VERSION\"" "$WF"'
secret_names() {   # each of LoopWorkspace's secrets: given by its own name in both steps that need it
  local s
  for s in TEAMID FASTLANE_KEY_ID FASTLANE_ISSUER_ID FASTLANE_KEY GH_PAT MATCH_PASSWORD; do
    [ "$(grep -cF "$s: \${{ secrets.$s }}" "$WF")" = 2 ] || return 1
  done
}
check "the browser-build steps use LoopWorkspace's secret names" secret_names
check "\"Remove the signing files\" always runs for device builds" [ "$(step_field "Remove the signing files" if)" = "always() && env.BUILD_TARGET == 'device'" ]
step_script "Remove the signing files"
mkdir -p "$R/signing/profiles" "$R/match/out" && : >"$R/signing/cert.p12" && : >"$R/match/out/x.p12"
run cleanup -- bash -e "$T/step.sh"
check "the clean-up step deletes SIGNING_DIR and match's work folder" eval '[ "$rc" = 0 ] && [ ! -e "$R/signing" ] && [ ! -e "$R/match" ] && has "$T/$last.out" "Signing files deleted."'
check "the upload runs only after the Loop.ipa step succeeded (or was skipped)" eval '[ "$(step_field "Upload the results and logs" if)" = "always() && steps.ipa.outcome != '"'"'failure'"'"' && steps.ipa.outcome != '"'"'cancelled'"'"'" ] &&
  [ "$(grep -nF "id: ipa" "$WF" | cut -d: -f1)" -lt "$(grep -nF "name: Upload the results and logs" "$WF" | cut -d: -f1)" ]'

step_script "Signed build summary (Loop.ipa kept or deleted)" && cp "$T/step.sh" "$T/ipa.sh"
ipa_case() {   # ipa_case NAME [VAR=value ...]: the step in a fresh folder with out/Loop.ipa and out/signing-summary.md
  local name="$1"; shift
  rm -rf "$T/ipa-$name"; mkdir -p "$T/ipa-$name/out"
  printf 'PK fake\n' >"$T/ipa-$name/out/Loop.ipa"
  printf 'Certificate: `Apple Distribution: Throwaway test`\n| Loop | %s |\n' "$APPID" >"$T/ipa-$name/out/signing-summary.md"
  run "ipa-$name" GITHUB_STEP_SUMMARY="$T/ipa-$name/summary.md" "$@" -- bash -c "cd '$T/ipa-$name' && bash '$T/ipa.sh'"
}
ipa_case public OUTCOME=success PRIVATE_REPO=false KEEP_IPA=true
check "public repository: Loop.ipa deleted even with keep_ipa, and why; the signing summary shown" eval '[ "$rc" = 0 ] && [ ! -e "$T/ipa-public/out/Loop.ipa" ] &&
  has "$T/ipa-public/summary.md" "Loop.ipa was deleted** after the checks, and is not in the artifact: this repository is public" &&
  has "$T/ipa-public/summary.md" "| Loop | $APPID |" && has "$T/ipa-public/summary.md" "Nothing was uploaded to TestFlight"'
ipa_case private OUTCOME=success PRIVATE_REPO=true KEEP_IPA=false
check "private repository without keep_ipa: deleted, says keep_ipa was not ticked" eval '[ "$rc" = 0 ] && [ ! -e "$T/ipa-private/out/Loop.ipa" ] && has "$T/ipa-private/summary.md" "the input keep_ipa was not ticked"'
ipa_case keep OUTCOME=success PRIVATE_REPO=true KEEP_IPA=true
check "private repository with keep_ipa: kept, and said so" eval '[ "$rc" = 0 ] && [ -s "$T/ipa-keep/out/Loop.ipa" ] && has "$T/ipa-keep/summary.md" "Loop.ipa is kept"'
ipa_case failed OUTCOME=failure PRIVATE_REPO=true KEEP_IPA=false
check "a failed build: no signing summary claimed" eval 'has "$T/ipa-failed/summary.md" "No signed Loop.ipa: the build or the signing checks did not finish (build: failure)" && hasnt "$T/ipa-failed/summary.md" "Signed, and every signature"'
step_script "Start" && cp "$T/step.sh" "$T/start.sh"
for c in "true true device-ipa-7-1" "true false device-logs-7-1" "false true device-logs-7-1-PUBLIC-anyone-can-download"; do
  read -r priv keep name <<<"$c"
  run name BUILD_TARGET=device PRIVATE_REPO="$priv" KEEP_IPA="$keep" RUN=7-1 GITHUB_ENV="$T/env-name" -- bash -e "$T/start.sh"
  check "artifact name (private=$priv, keep_ipa=$keep): loop-linux-build-$name" grep -qxF "ARTIFACT=loop-linux-build-$name" "$T/env-name"
  rm -f "$T/env-name"
done

echo "== The fetched files through tools/loop-signing.py (App Store profiles, distribution certificate)"
# Loop's entitlements files as on LoopWorkspace dev (docs/SIGNING-DESIGN.md, section 2), and a dev-like Loop.app with
# the browser build's bundle IDs (com.TEAMID.loopkit.Loop and below)
LOOP="$T/Loop"
mkdir -p "$LOOP/Loop" "$LOOP/Loop Intent Extension" "$LOOP/Loop Widget Extension/Bootstrap"
python3 -I - "$LOOP" <<'EOF'
import plistlib, sys
d = sys.argv[1]
group = {"com.apple.security.application-groups": ["$(APP_GROUP_IDENTIFIER)"]}
app = {"aps-environment": "development", "com.apple.developer.healthkit": True, "com.apple.developer.healthkit.access": [],
       "com.apple.developer.healthkit.background-delivery": True, "com.apple.developer.nfc.readersession.formats": ["TAG"],
       "com.apple.developer.siri": True, "com.apple.developer.usernotifications.time-sensitive": True, **group}
for path, ent in (("Loop/Loop.entitlements", app), ("Loop Intent Extension/Loop Intent Extension.entitlements", group),
                  ("Loop Widget Extension/Bootstrap/LoopWidgetExtension.entitlements", group)):
    plistlib.dump(ent, open(f"{d}/{path}", "wb"))
EOF
mkapp() {   # mkapp DIR APP_ID: Loop.app with Info.plists only (plan reads no executables)
  python3 -I - "$1" "$2" <<'EOF'
import os, plistlib, sys
a, i = sys.argv[1], sys.argv[2]
for rel, ident in (("", i), ("PlugIns/Loop Intent Extension.appex", i + ".Loop-Intent-Extension"),
                   ("PlugIns/LoopWidgetExtension.appex", i + ".LoopWidgetExtension"), ("Watch/LoopWatch.app", i + ".LoopWatch")):
    os.makedirs(os.path.join(a, rel), exist_ok=True)
    plistlib.dump({"CFBundleIdentifier": ident, "CFBundleExecutable": "x"}, open(os.path.join(a, rel, "Info.plist"), "wb"))
EOF
}
mkapp "$T/app/Loop.app" "$APPID"
mkapp "$T/app-cli/Loop.app" "com.$TEAM.loopkit"
plan() {   # plan NAME SIGNING_DIR APP: loop-signing.py plan, output in $T/NAME.out, the plan in $T/NAME.plan
  rm -rf "$T/$1.plan"; mkdir -p "$T/$1.plan"
  run "$1" TEAM_ID="$TEAM" MAIN_APP_BUNDLE_IDENTIFIER="com.$TEAM.loopkit" -- python3 -I "$ROOT/tools/loop-signing.py" plan "$3" "$2" "$LOOP" "$T/$1.plan"
}
ent() {   # ent FILE KEY: that entitlement as JSON (true, "production", ["group…"])
  python3 -I -c 'import json, plistlib, sys; print(json.dumps(plistlib.load(open(sys.argv[1], "rb")).get(sys.argv[2])))' "$@"
}
plan appstore "$T/fetched-signing" "$T/app/Loop.app"
P="$T/appstore.plan"
check "App Store profiles and an Apple Distribution certificate pass every check" eval '[ "$rc" = 0 ] && has "$T/$last.out" "(distribution)" &&
  has "$T/$last.out" "Loop ($APPID): profile \"match AppStore $APPID\" (AppStore_$APPID.mobileprovision), App Store, team $TEAM"'
check "the bundle IDs and app group are the browser build's: $APPID, $GROUP" eval 'has "$T/$last.out" "bundle ids: $APPID, as LoopKit'"'"'s browser build" && has "$T/$last.out" "app group $GROUP" &&
  has "$T/$last.out" "WatchApp ($APPID.LoopWatch): profile"'
APPENT="$(awk -F'\t' -v id="$APPID" '$4 == id { print $3 }' "$P/plan.tsv")"
check "signed as App Store: push production (the profile's), get-task-allow false, beta-reports-active, the app group" eval '[ "$(ent "$APPENT" aps-environment)" = "\"production\"" ] &&
  [ "$(ent "$APPENT" get-task-allow)" = false ] && [ "$(ent "$APPENT" beta-reports-active)" = true ] &&
  [ "$(ent "$APPENT" com.apple.security.application-groups)" = "[\"$GROUP\"]" ] && [ "$(ent "$APPENT" application-identifier)" = "\"$TEAM.$APPID\"" ]'
check "the App Store note: installs only through TestFlight" has "$T/$last.out" "!! An App Store profile: this .ipa installs only through TestFlight"
SUM="$P/summary.md"
check "summary: certificate name and date, team, every bundle ID with profile, kind, expiry and entitlements" eval 'has "$SUM" "Certificate: \`Apple Distribution: Throwaway test ($TEAM)\` (distribution), valid until" &&
  has "$SUM" "team \`$TEAM\`" && has "$SUM" "| Loop | $APPID | match AppStore $APPID | App Store | " &&
  has "$SUM" "| Loop Widget Extension | $APPID.LoopWidgetExtension |" && has "$SUM" "| WatchApp | $APPID.LoopWatch |" &&
  has "$SUM" "com.apple.developer.usernotifications.time-sensitive, com.apple.security.application-groups |" && has "$SUM" "installs only through TestFlight"'
check "summary: no password, no key" eval 'hasnt "$SUM" "$CERT_PW" && hasnt "$SUM" "PRIVATE KEY" && hasnt "$SUM" "$MATCH_KEY_LINE"'

# The same checks still apply to App Store profiles: one variant each
signing_from() {   # signing_from NAME MATCH_SRC_ARGS...: a SIGNING_DIR made by match-signing.sh from such a source
  match_src "src-$1" "${@:2}" || exit 1
  rm -rf "$S"
  run "fetch-$1" "${SECRET_ENV[@]}" STUB_MATCH_SRC="$T/src-$1" -- "$MS" fetch
  rm -rf "$T/sd-$1"; cp -R "$S" "$T/sd-$1"
}
signing_from expired dist "$APP_CAPS" -1
plan expired "$T/sd-expired" "$T/app/Loop.app"
check "an expired App Store profile is refused" eval 'failed_with "expired on" && has "$T/$last.out" "nothing was signed"'
signing_from team dist "$APP_CAPS" 30 OTHERB6789
plan team "$T/sd-team" "$T/app/Loop.app"
check "App Store profiles of another team are refused" failed_with "is for team OTHERB6789, but TEAM_ID is $TEAM"
signing_from nots dist "$(python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); d.pop("com.apple.developer.usernotifications.time-sensitive"); print(json.dumps(d))' "$APP_CAPS")"
plan nots "$T/sd-nots" "$T/app/Loop.app"
check "a profile without Time Sensitive Notifications (added by hand in the browser build) is named" failed_with "Loop ($APPID): entitlement com.apple.developer.usernotifications.time-sensitive (requested by Loop/Loop.entitlements) is not in profile"
signing_from devcert devel
plan devcert "$T/sd-devcert" "$T/app/Loop.app"
check "App Store profiles with an Apple Development certificate: the kinds do not fit" failed_with "is of kind App Store, but cert.p12 holds a development certificate (Apple Development: Throwaway test ($TEAM)); App Store profiles are signed with an Apple Distribution certificate"
signing_from devprof dist "$APP_CAPS" 30 "$TEAM" development
plan devprof "$T/sd-devprof" "$T/app/Loop.app"
check "a Development profile with an Apple Distribution certificate: the kinds do not fit" failed_with "is of kind Development, but cert.p12 holds a distribution certificate"
plan cli "$T/fetched-signing" "$T/app-cli/Loop.app"
check "an app built without Loop's .Loop (MAIN_APP_BUNDLE_IDENTIFIER on the command line): no browser-build profile fits, and why" eval 'failed_with "Loop (com.$TEAM.loopkit): no profile in" &&
  has "$T/$last.out" "the profiles are for com.$TEAM.loopkit.Loop, as in LoopKit'"'"'s browser build, but the app was built as com.$TEAM.loopkit"'

echo "== Secrets"
last=""
leaks() {   # leaks FILE: lines with a secret value, except GitHub's ::add-mask:: lines (the runner hides those)
  local v
  for v in "$PAT" "$MATCH_PW" "$KEY_ID" "$ISSUER" "$API_KEY_LINE" "$AUTH" "$CERT_PW" "$MATCH_KEY_LINE"; do
    grep -vF "::add-mask::" "$1" | grep -F -- "$v"
  done
}
newlog
check "no secret in any output (the API key, GH_PAT, MATCH_PASSWORD, the git header, the new password, the key)" eval '[ -z "$(leaks "$T/all.out")" ]'
check "no secret in any argument list (fastlane, gh, openssl): openssl gets the password file's path" eval '[ -z "$(leaks "$T/stub-all.log")" ] &&
  grep -q "^OPENSSL:.*\[-passout\] \[file:.*/cert.password\]" "$T/stub-all.log" && grep -q "^FASTLANE:" "$T/stub-all.log" && grep -q "^GH:" "$T/stub-all.log"'
check "the leak check would see them: the secrets are in fastlane's environment" eval 'grep -qF "$MATCH_PW" "$T/fastlane.env" && grep -qF "$AUTH" "$T/fastlane.env"'

echo; echo "passed $pass, failed $failed"
[ -z "${KEEP:-}" ] || echo "(KEEP: the outputs are in $T)"
[ "$failed" = 0 ]
