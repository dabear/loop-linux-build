#!/usr/bin/env bash
# GitHub Actions: Xcode.app from GitHub's macOS runner (label xcode-27), packed into this repository's cache by
# "1 · Get Xcode (one time)" (source github-macos-runner) and unpacked on Linux by "2 · Build Loop".
#
#   xcode-app.sh pinned-build VERSION       the Xcode build pinned for VERSION (27 and 27.0 are the same); fails for
#                                           a version not in the table below
#   xcode-app.sh key VERSION                the cache key, xcode-app-<version>-<build>
#   xcode-app.sh archive-name VERSION BUILD zst|gz    the archive's file name
#   xcode-app.sh find VERSION               (macOS) the Xcode*.app in APPS_DIR (default /Applications) whose version is
#                                           VERSION; prints its real path (symlinks resolved)
#   xcode-app.sh check-build APP VERSION    its ProductBuildVersion (Contents/version.plist) is the pinned build
#   xcode-app.sh verify APP                 (macOS) Gatekeeper accepts it with an Apple source, and it is signed by
#                                           Apple (Software Signing up to Apple Root CA, Xcode's team ID)
#   xcode-app.sh pack APP OUTDIR VERSION BUILD   tar (symlinks and permissions kept; zstd if there, else gzip) and a
#                                           .sha256 file beside it; prints the sizes; fails above CACHE_LIMIT_BYTES
#   xcode-app.sh unpack DIR DEST            checks the archive in DIR against its .sha256, unpacks it into DEST and
#                                           prints the .app's path as the last line
# Messages go to standard error; standard output has only the result. Exit 1 with ::error:: on GitHub Actions.
set -euo pipefail

# The Xcode builds this project accepts for each version, as GitHub's macOS 27 image has them. Keep in step with
# docs/VERSIONS.md. The pinned Xcode (the default everywhere) is 27.0.
pinned_build_for() {
  case "$1" in
    27.0) echo 27A266a ;;
    27.1) echo 27A9275 ;;
    27.2) echo 27B52 ;;
    27.3) echo 27C47 ;;
    *) return 1 ;;
  esac
}
KNOWN_VERSIONS="27.0 27.1 27.2 27.3"

# Apple's code signing team ID for Xcode, as codesign -dvv prints it (TeamIdentifier=). Checked on every run.
EXPECTED_TEAM_ID="${EXPECTED_TEAM_ID:-59GAB85EFG}"
EXPECTED_IDENTIFIER=com.apple.dt.Xcode
# GitHub's cache holds 10 GB per repository; stay below it with some room.
CACHE_LIMIT_BYTES="${CACHE_LIMIT_BYTES:-9500000000}"
SPCTL="${SPCTL:-spctl}"
CODESIGN="${CODESIGN:-codesign}"
APPS_DIR="${APPS_DIR:-/Applications}"

say() { echo "$*" >&2; }
die() {
  if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::error::$*" >&2; else echo "error: $*" >&2; fi
  exit 1
}

# 27 -> 27.0; 27.1 stays
norm_version() { case "$1" in *.*) echo "$1" ;; *) echo "$1.0" ;; esac; }

# plist_get FILE KEY: a string value. plutil on macOS; elsewhere (the tests on Linux) a plain XML plist is read with awk.
PLUTIL_BIN="${PLUTIL_BIN:-/usr/bin/plutil}"
plist_get() {
  if [ -x "$PLUTIL_BIN" ]; then
    "$PLUTIL_BIN" -extract "$2" raw -o - "$1" 2>/dev/null
  else
    awk -v k="<key>$2</key>" '
      found && /<string>/ { sub(/.*<string>/, ""); sub(/<\/string>.*/, ""); print; ok = 1; exit }
      index($0, k) { found = 1; if (sub(/.*<\/key>[[:space:]]*<string>/, "")) { sub(/<\/string>.*/, ""); print; ok = 1; exit } }
      END { exit !ok }' "$1"
  fi
}

human() { awk -v b="$1" 'BEGIN { printf "%.2f GB", b / 1000000000 }'; }
file_bytes() { wc -c <"$1" | tr -d ' '; }
sha256_of() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
sha256_check() { if command -v sha256sum >/dev/null; then sha256sum --check --status "$1"; else shasum -a 256 --check --status "$1"; fi; }

pinned_build() {
  local v; v="$(norm_version "$1")"
  pinned_build_for "$v" || die "Xcode $1 is not in this project's table of Xcode builds ($KNOWN_VERSIONS; docs/VERSIONS.md). Use one of those, or add the version and its build to .github/scripts/xcode-app.sh and docs/VERSIONS.md."
}

cache_key() {
  local v b
  v="$(norm_version "$1")"
  b="$(pinned_build "$v")"   # its own line: a failure stops here
  echo "xcode-app-$v-$b"
}

archive_name() {
  case "$3" in zst|gz) ;; *) die "archive-name: compression must be zst or gz (got \"$3\")" ;; esac
  echo "Xcode-$(norm_version "$1")-$2.app.tar.$3"
}

find_app() {
  local want app v found="" seen=""
  want="$(norm_version "$1")"
  pinned_build "$want" >/dev/null
  # GitHub's names first (Xcode_27.app for 27.0, Xcode_27.1.app), then any other Xcode*.app with that version
  for app in "$APPS_DIR/Xcode_$want.app" "$APPS_DIR/Xcode_${want%.0}.app" "$APPS_DIR"/Xcode*.app; do
    [ -f "$app/Contents/version.plist" ] || continue
    v="$(plist_get "$app/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)" ||
      v="$(plist_get "$app/Contents/version.plist" CFBundleShortVersionString 2>/dev/null)" || v="?"
    seen="$seen $(basename "$app")=$v"
    if [ "$v" != "?" ] && [ "$(norm_version "$v")" = "$want" ]; then found="$app"; break; fi
  done
  [ -n "$found" ] || die "no Xcode $want in $APPS_DIR on this runner (found:${seen:- none}). The runner label xcode-27 should have it; see docs/GITHUB-ACTIONS.md."
  # The real folder, not a symlink to it (tar would pack only the link)
  (cd -P "$found" && pwd)
}

check_build() {
  local app="$1" want build pinned
  want="$(norm_version "$2")"
  pinned="$(pinned_build "$want")"
  [ -f "$app/Contents/version.plist" ] || die "$app/Contents/version.plist is missing: not an Xcode.app"
  build="$(plist_get "$app/Contents/version.plist" ProductBuildVersion)" || die "no ProductBuildVersion in $app/Contents/version.plist"
  if [ "$build" != "$pinned" ]; then
    die "$app is Xcode build $build, but this project pins Xcode $want to build $pinned (docs/VERSIONS.md). GitHub's runner image has changed: check the new build, then update the table in .github/scripts/xcode-app.sh and docs/VERSIONS.md, or choose another xcode_version."
  fi
  say "Xcode $want: build $build, the pinned one ($app/Contents/version.plist, ProductBuildVersion)."
}

verify_app() {
  local app="$1" out status team ident auths
  [ -d "$app" ] || die "$app is not a folder"

  # 1. Gatekeeper. A runner may have assessments turned off ("override=security disabled", no source): turn them on
  # (this runner is thrown away after the job), so spctl really evaluates the signature.
  status="$("$SPCTL" --status 2>&1 || true)"
  if grep -q 'assessments disabled' <<<"$status"; then
    say "Gatekeeper assessments are off on this runner; turning them on for this check (sudo spctl --master-enable)."
    sudo -n "$SPCTL" --master-enable >&2 || say "could not turn them on; the check below will say so"
  fi
  out="$("$SPCTL" --assess --type execute -vv "$app" 2>&1)" || {
    say "$out"; die "Gatekeeper (spctl --assess) rejected $app: not used."; }
  say "spctl --assess --type execute -vv:"; printf '%s\n' "$out" | sed 's/^/   /' >&2
  grep -q ': accepted$' <<<"$out" || die "spctl did not say \"accepted\" for $app."
  grep -qE '^source=Apple( System)?$' <<<"$out" ||
    die "spctl accepted $app but not with an Apple source (expected source=Apple; see the lines above). Not used."

  # 2. The signature's certificate chain, identifier and team (codesign -dvv reads the signature; it does not hash
  # every file: a full codesign --verify --deep of Xcode takes too long here).
  out="$("$CODESIGN" -dvv "$app" 2>&1)" || { say "$out"; die "codesign -dvv could not read the signature of $app."; }
  say "codesign -dvv:"; printf '%s\n' "$out" | grep -E '^(Identifier|Authority|TeamIdentifier)=' | sed 's/^/   /' >&2
  ident="$(printf '%s\n' "$out" | sed -n 's/^Identifier=//p' | head -1)"
  [ "$ident" = "$EXPECTED_IDENTIFIER" ] || die "$app is signed as \"$ident\", not $EXPECTED_IDENTIFIER."
  auths="$(printf '%s\n' "$out" | sed -n 's/^Authority=//p' | tr '\n' '|')"
  [ "$auths" = "Software Signing|Apple Code Signing Certification Authority|Apple Root CA|" ] ||
    die "$app's certificate chain is \"${auths%|}\", not Apple's (Software Signing, Apple Code Signing Certification Authority, Apple Root CA)."
  team="$(printf '%s\n' "$out" | sed -n 's/^TeamIdentifier=//p' | head -1)"
  if [ "$team" != "$EXPECTED_TEAM_ID" ]; then
    die "$app has TeamIdentifier=${team:-(none)}, but this project expects Apple's Xcode team ID $EXPECTED_TEAM_ID. If Apple really signs Xcode with $team now, check that, then update EXPECTED_TEAM_ID in .github/scripts/xcode-app.sh and docs/GITHUB-ACTIONS.md."
  fi
  say "Checked: Gatekeeper accepted it (source=Apple); signed as $ident by Software Signing < Apple Code Signing Certification Authority < Apple Root CA, TeamIdentifier=$team. Not checked: every file's hash (no codesign --verify --deep)."
}

pack_app() {
  local app="$1" outdir="$2" version build comp name out app_kb bytes tarflags=()
  version="$(norm_version "$3")"; build="$4"
  [ -d "$app" ] || die "$app is not a folder"
  case "${COMPRESS:-auto}" in
    auto) if command -v zstd >/dev/null; then comp=zst; else comp=gz; fi ;;
    zst|gz) comp="$COMPRESS" ;;
    *) die "COMPRESS must be auto, zst or gz" ;;
  esac
  if [ "$comp" = gz ]; then
    say "::warning::zstd is not on this runner: packing with gzip (slower, larger). actions/cache also saves without zstd here, so a Linux runner with zstd may not find the entry."
  fi
  name="$(archive_name "$version" "$build" "$comp")"
  mkdir -p "$outdir"
  out="$outdir/$name"
  rm -f "$out" "$out.sha256"
  app_kb="$(du -sk "$app" | awk '{print $1}')"
  say "Xcode.app on disk: $(human $((app_kb * 1024))) ($app)"
  # macOS's tar (bsdtar): no extended attributes, ACLs, file flags or AppleDouble ._ files, which Linux does not need
  # (and x86Sim would otherwise see ._ files in the SDK). Symlinks stay symlinks; permissions are kept.
  if grep -q bsdtar <<<"$(tar --version 2>/dev/null)"; then tarflags=(--no-mac-metadata --no-xattrs --no-acls --no-fflags); fi
  say "Packing $(basename "$app") into $name ..."
  if [ "$comp" = zst ]; then
    COPYFILE_DISABLE=1 tar ${tarflags[@]+"${tarflags[@]}"} -cf - -C "$(dirname "$app")" "$(basename "$app")" | zstd -q -T0 -6 -o "$out"
  else
    COPYFILE_DISABLE=1 tar ${tarflags[@]+"${tarflags[@]}"} -cf - -C "$(dirname "$app")" "$(basename "$app")" | gzip -6 >"$out"
  fi
  (cd "$outdir" && sha256_of "$name" >"$name.sha256")
  bytes="$(file_bytes "$out")"
  say "Archive: $(human "$bytes") ($name); SHA-256: $(cut -d' ' -f1 "$out.sha256")"
  if [ "$bytes" -gt "$CACHE_LIMIT_BYTES" ]; then
    rm -f "$out" "$out.sha256"
    die "the archive is $(human "$bytes"), more than $(human "$CACHE_LIMIT_BYTES"): it would not fit in GitHub's 10 GB cache per repository. Nothing saved."
  fi
  echo "$out"
}

unpack_app() {
  local dir="$1" dest="$2" archive="" f app
  for f in "$dir"/Xcode-*.app.tar.zst "$dir"/Xcode-*.app.tar.gz; do [ -f "$f" ] && { archive="$f"; break; }; done
  [ -n "$archive" ] || die "no Xcode-*.app.tar.zst or .tar.gz in $dir"
  [ -f "$archive.sha256" ] || die "$(basename "$archive").sha256 is missing in $dir: the cache entry is incomplete."
  say "Checking $(basename "$archive") ($(human "$(file_bytes "$archive")")) against its SHA-256 ..."
  (cd "$dir" && sha256_check "$(basename "$archive").sha256") ||
    die "$(basename "$archive") does not match the SHA-256 recorded when it was packed. Delete that cache entry (Actions > Caches) and run \"1 · Get Xcode (one time)\" again."
  say "SHA-256 matches."
  mkdir -p "$dest"
  case "$archive" in
    *.zst) zstd -q -dc "$archive" | tar -xpf - -C "$dest" ;;
    *.gz) gzip -dc "$archive" | tar -xpf - -C "$dest" ;;
  esac
  app=""
  for f in "$dest"/*.app; do [ -d "$f" ] && { app="$f"; break; }; done
  [ -n "$app" ] && [ -f "$app/Contents/version.plist" ] || die "the archive held no Xcode.app"
  say "Unpacked: $app ($(du -sh "$app" 2>/dev/null | cut -f1) on disk)"
  echo "$app"
}

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 64; }

case "${1:-}" in
  pinned-build) [ $# = 2 ] || usage; pinned_build "$2" ;;
  key) [ $# = 2 ] || usage; cache_key "$2" ;;
  archive-name) [ $# = 4 ] || usage; archive_name "$2" "$3" "$4" ;;
  find) [ $# = 2 ] || usage; find_app "$2" ;;
  check-build) [ $# = 3 ] || usage; check_build "$2" "$3" ;;
  verify) [ $# = 2 ] || usage; verify_app "$2" ;;
  pack) [ $# = 5 ] || usage; pack_app "$2" "$3" "$4" "$5" ;;
  unpack) [ $# = 3 ] || usage; unpack_app "$2" "$3" ;;
  *) usage ;;
esac
