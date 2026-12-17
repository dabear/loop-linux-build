#!/usr/bin/env bash
# "2 · Build Loop", device builds with your Loop browser-build secrets (input signing_secrets = loop-browser-build):
# the App Store certificate and profiles that LoopWorkspace's browser build keeps in your private Match-Secrets
# repository, fetched with fastlane match, read-only (nothing is created, renewed or revoked there or at Apple), into the
# SIGNING_DIR layout sign-loop.sh reads. docs/SIGNING-DESIGN.md, section 6.
#
#   match-signing.sh check   the secrets are set and well-formed, masked in the log (seconds; the first job runs it)
#   match-signing.sh fetch   check, then fastlane match into $RUNNER_TEMP/match (deleted at the end, also on failure),
#                            then $RUNNER_TEMP/signing (0700): cert.p12 (the certificate and its key, under a new random
#                            password), cert.password, profiles/*.mobileprovision (files 0600). SIGNING_DIR goes to
#                            $GITHUB_ENV. The workflow deletes $RUNNER_TEMP/signing in a step that always runs.
#
# Environment. The secrets, with LoopWorkspace's names: TEAMID FASTLANE_KEY_ID FASTLANE_ISSUER_ID FASTLANE_KEY GH_PAT
# MATCH_PASSWORD. MATCH_SECRETS_REPO (owner/name; default $GITHUB_REPOSITORY_OWNER/Match-Secrets, as LoopWorkspace's
# fastlane/Matchfile), MAIN_APP_BUNDLE_IDENTIFIER (empty or com.$TEAMID.loopkit), FASTLANE and GH (the commands, default
# fastlane and gh), RUNNER_TEMP, GITHUB_ENV.
# No secret is ever a command's argument or printed: they reach fastlane, git, gh and openssl as environment variables
# and 0600 files, and each value, and each value made from one, is masked (::add-mask::) before anything else runs.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SECRETS=(TEAMID FASTLANE_KEY_ID FASTLANE_ISSUER_ID FASTLANE_KEY GH_PAT MATCH_PASSWORD)
SETUP="LoopDocs, browser build, secrets: https://loopkit.github.io/loopdocs/browser/secrets/ (and LoopWorkspace's fastlane/testflight.md, \"Save 6 Secrets\")"
FASTLANE="${FASTLANE:-fastlane}"
GH="${GH:-gh}"

# mask VALUE: every line of it, for GitHub's log (a multi-line key is masked line by line). No here-string: bash may
# write those to a temporary file.
mask() {
  local rest="$1" line
  while [ -n "$rest" ]; do
    line="${rest%%$'\n'*}"
    if [ "$line" = "$rest" ]; then rest=""; else rest="${rest#*$'\n'}"; fi
    line="${line%$'\r'}"
    case "$line" in ""|-----*) continue ;; esac   # the key's BEGIN / END lines are not secret
    echo "::add-mask::$line"
  done
}

what() {
  case "$1" in
    TEAMID) echo "your Apple Developer team ID (10 capital letters and digits)" ;;
    FASTLANE_KEY_ID) echo "the Key ID of your App Store Connect API key" ;;
    FASTLANE_ISSUER_ID) echo "the Issuer ID shown with your App Store Connect API keys" ;;
    FASTLANE_KEY) echo "the whole text of that key's .p8 file, BEGIN and END lines included" ;;
    GH_PAT) echo "your GitHub personal access token (repo scope), which reads Match-Secrets" ;;
    MATCH_PASSWORD) echo "the password your Match-Secrets repository is encrypted with" ;;
  esac
}

# The secrets: masked first, then each missing or malformed one named (never its value)
check_secrets() {
  local s bad=0 missing=()
  for s in "${SECRETS[@]}"; do [ -z "${!s:-}" ] || mask "${!s}"; done
  for s in "${SECRETS[@]}"; do
    if [ -z "${!s:-}" ]; then
      missing+=("$s")
      echo "::error::The secret $s is not set: $(what "$s"). Use the value from your LoopWorkspace browser build."
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    echo "::error::A signed build with your Loop browser-build secrets needs the same six secrets as LoopWorkspace's browser build (TEAMID, FASTLANE_KEY_ID, FASTLANE_ISSUER_ID, FASTLANE_KEY, GH_PAT, MATCH_PASSWORD) as secrets of this repository or its organization. Missing: ${missing[*]}. Add them under Settings > Secrets and variables > Actions, with the values you saved when you set up the browser build. How to make each one: $SETUP. Or set signing_secrets to signing-files (docs/GITHUB-ACTIONS.md)."
    return 1
  fi
  if ! [[ "$TEAMID" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "::error::The secret TEAMID is set but is not 10 capital letters and digits. Copy it again from Apple Developer > Membership ($SETUP)."
    bad=1
  fi
  case "$FASTLANE_KEY" in
    *"-----BEGIN PRIVATE KEY-----"*"-----END PRIVATE KEY-----"*) ;;
    *) echo "::error::The secret FASTLANE_KEY is set but is not a private key: it must be the whole text of the .p8 file, from -----BEGIN PRIVATE KEY----- to -----END PRIVATE KEY----- ($SETUP)."; bad=1 ;;
  esac
  case "${MAIN_APP_BUNDLE_IDENTIFIER:-}" in
    ""|"com.$TEAMID.loopkit") ;;
    *) echo "::error::The repository variable MAIN_APP_BUNDLE_IDENTIFIER is set to another value than com.<TEAMID>.loopkit. With the browser-build secrets it must be unset (or com.<TEAMID>.loopkit): Match-Secrets holds profiles only for the browser build's identifiers, com.<TEAMID>.loopkit.Loop and those below it."; bad=1 ;;
  esac
  [ "$bad" = 0 ] || return 1
  echo "The six browser-build secrets are set (values hidden)."
}

# The bundle IDs, as LoopWorkspace's Fastfile lists them for match (lanes build_loop and certs)
loop_ids() {
  local b="com.$TEAMID.loopkit.Loop"
  printf '%s\n' "$b" "$b.statuswidget" "$b.LoopWatch.watchkitextension" "$b.LoopWatch" "$b.Loop-Intent-Extension" \
    "$b.LoopWidgetExtension"
}

fetch() {
  check_secrets || exit 1
  : "${RUNNER_TEMP:?}" "${GITHUB_ENV:?}"
  local repo="${MATCH_SECRETS_REPO:-${GITHUB_REPOSITORY_OWNER:?}/Match-Secrets}"
  local dir="$RUNNER_TEMP/signing" work="$RUNNER_TEMP/match" vis auth rc=0 c key p n=0 cers=() names=""
  umask 077
  rm -rf "$dir" "$work"
  DONE=0
  # The work folder (match's clone, the plain key) always goes; SIGNING_DIR too unless it is complete
  trap 'rm -rf "'"$work"'"; [ "$DONE" = 1 ] || rm -rf "'"$dir"'"' EXIT
  mkdir -m 700 "$work" "$work/out" "$work/tmp" "$work/home" "$work/fastlane"
  die() { echo "::error::$*"; exit 1; }

  echo "== Match-Secrets: $repo (must be private, as LoopWorkspace requires)"
  if ! vis="$(GH_TOKEN="$GH_PAT" "$GH" repo view "$repo" --json visibility --jq .visibility 2>"$work/gh.err")"; then
    die "Could not read the repository $repo with the GH_PAT secret ($(head -n 1 "$work/gh.err")). LoopWorkspace's browser build creates a private Match-Secrets under the account or organization of your LoopWorkspace fork; run its \"1. Validate Secrets\" once if it is missing. Check that GH_PAT has the repo scope, and if Match-Secrets is under another account than this repository, set the repository variable MATCH_SECRETS_REPO to owner/Match-Secrets."
  fi
  case "$vis" in
    [Pp][Rr][Ii][Vv][Aa][Tt][Ee]) ;;
    *) die "The repository $repo is not private (visibility: $vis). It holds your signing certificate: make it private, as LoopWorkspace's workflows require, and run again." ;;
  esac

  # Git's authorization header, as LoopWorkspace's git_basic_authorization (owner:GH_PAT, base64), but as git
  # configuration in the environment (GIT_CONFIG_*), never on git's command line
  auth="$(printf '%s:%s' "${repo%%/*}" "$GH_PAT" | base64 | tr -d '\n')"
  mask "$auth"
  cp "$HERE/../match/Fastfile" "$work/fastlane/Fastfile"

  echo "== fastlane match: type appstore, read-only, bundle IDs:"
  loop_ids | sed 's/^/   /'
  (
    cd "$work"
    unset GH_PAT GH_TOKEN
    # Anything fastlane or match writes (the clone, caches) stays in the work folder
    export HOME="$work/home" TMPDIR="$work/tmp" GIT_TERMINAL_PROMPT=0
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="http.https://github.com/.extraheader"
    export GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $auth"
    export LLB_MATCH_GIT_URL="https://github.com/$repo.git" LLB_MATCH_OUTPUT="$work/out"
    LLB_APP_IDENTIFIERS="$(loop_ids | paste -sd, -)"
    export LLB_APP_IDENTIFIERS
    export FASTLANE_SKIP_UPDATE_CHECK=1 FASTLANE_HIDE_CHANGELOG=1 FASTLANE_OPT_OUT_USAGE=1 FASTLANE_DISABLE_COLORS=1 CI=true
    "$FASTLANE" loop_linux_signing
  ) || rc=$?
  if [ "$rc" != 0 ]; then
    die "fastlane match could not fetch the certificate and profiles from $repo (exit $rc; read-only, so nothing was changed there or at Apple). See the lines above. Usual causes: MATCH_PASSWORD is not the password Match-Secrets was made with; the Distribution certificate expired or was revoked, or a profile is missing (run LoopWorkspace's \"2. Add Identifiers\" and \"3. Create Certificates\", then this again); Apple's latest program license agreement is not yet accepted at https://developer.apple.com/account. LoopDocs: https://loopkit.github.io/loopdocs/browser/bb-errors/"
  fi

  echo "== The signing files for sign-loop.sh"
  while IFS= read -r -d '' c; do cers+=("$c"); done < <(find "$work/out" -type f -name '*.cer' -print0)
  [ "${#cers[@]}" = 1 ] || die "match gave ${#cers[@]} certificates (.cer), expected one."
  c="${cers[0]}"
  key="${c%.cer}.p12"
  [ -f "$key" ] || die "match gave no private key ($(basename "$key")) for the certificate $(basename "$c")."
  openssl x509 -inform DER -in "$c" -out "$work/cert.pem" 2>/dev/null || openssl x509 -in "$c" -out "$work/cert.pem" \
    || die "match's certificate $(basename "$c") cannot be read."
  # match keeps the private key as <id>.p12: a PEM key (as fastlane's cert writes it), else DER or PKCS#12 without a
  # password; tried in that order
  openssl pkey -in "$key" -out "$work/key.pem" 2>/dev/null \
    || openssl pkey -inform DER -in "$key" -out "$work/key.pem" 2>/dev/null \
    || openssl pkcs12 -in "$key" -nocerts -nodes -passin pass: -out "$work/key.pem" 2>/dev/null \
    || openssl pkcs12 -legacy -in "$key" -nocerts -nodes -passin pass: -out "$work/key.pem" 2>/dev/null \
    || die "match's private key $(basename "$key") cannot be read."
  [ "$(openssl pkey -in "$work/key.pem" -pubout)" = "$(openssl x509 -in "$work/cert.pem" -noout -pubkey)" ] \
    || die "match's private key does not belong to its certificate."
  mkdir -m 700 "$dir" "$dir/profiles"
  # A new random password for cert.p12 (it never leaves this runner): written by openssl to the file, masked
  openssl rand -hex 32 >"$dir/cert.password"
  IFS= read -r p <"$dir/cert.password"
  echo "::add-mask::$p"
  p=""
  # 3DES and SHA-1 MAC: a p12 rcodesign, OpenSSL 1 and 3 and macOS all read
  openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "Loop signing (match)" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -passout "file:$dir/cert.password" -out "$dir/cert.p12" \
    || die "openssl could not pack cert.p12."
  rm -f "$work/key.pem"
  while IFS= read -r -d '' p; do
    cp "$p" "$dir/profiles/"
    n=$((n + 1))
    names="${names:+$names, }$(basename "$p")"
  done < <(find "$work/out" -type f -name '*.mobileprovision' -print0 | sort -z)
  [ "$n" -gt 0 ] || die "match gave no provisioning profiles."
  chmod 600 "$dir/cert.p12" "$dir/cert.password" "$dir"/profiles/*
  echo "   cert.p12: $(openssl x509 -in "$work/cert.pem" -noout -subject | sed 's/^subject= *//'), with its private key"
  echo "   cert.password: a new random password (hidden)"
  echo "   profiles: $n ($names)"
  echo "SIGNING_DIR=$dir" >>"$GITHUB_ENV"
  DONE=1
}

case "${1:-}" in
  check) check_secrets ;;
  fetch) fetch ;;
  *) echo "usage: $0 check | fetch" >&2; exit 64 ;;
esac
