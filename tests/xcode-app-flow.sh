#!/usr/bin/env bash
# Tests .github/scripts/xcode-app.sh (Xcode.app from GitHub's macOS runner) with stand-ins: a small fake Xcode.app
# (version.plist, a symlink, an executable), and fake spctl, codesign and sudo. No GitHub, no Apple software.
# Runs on Linux or a Mac:  tests/xcode-app-flow.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
XA="$ROOT/.github/scripts/xcode-app.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
pass=0 failed=0 rc=0 last=""
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() { failed=$((failed + 1)); echo "FAIL $* (exit $rc)"; [ -z "$last" ] || sed 's/^/     | /' "$T/$last.out" | tail -n 8; }
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
has()  { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }

# mkapp DIR NAME VERSION BUILD: a fake Xcode.app
mkapp() {
  local app="$1/$2"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Developer/Platforms/WatchOS.platform"
  for f in version.plist Info.plist; do
    cat >"$app/Contents/$f" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleShortVersionString</key>
	<string>$3</string>
	<key>ProductBuildVersion</key>
	<string>$4</string>
</dict>
</plist>
EOF
  done
  printf '#!/bin/sh\necho xcode\n' >"$app/Contents/MacOS/Xcode"; chmod 755 "$app/Contents/MacOS/Xcode"
  echo sdk >"$app/Contents/Developer/Platforms/WatchOS.platform/Info.plist"; chmod 640 "$app/Contents/Developer/Platforms/WatchOS.platform/Info.plist"
  ln -s ../MacOS/Xcode "$app/Contents/Developer/xcode-link"
}

# Fake spctl: Gatekeeper off until "sudo spctl --master-enable"; the source comes from STUB_SOURCE.
cat >"$T/bin/spctl" <<'EOF'
#!/bin/sh
case "$1" in
  --status) if [ -f "$STUB_DIR/gk-on" ] || [ "${STUB_GK:-on}" = on ]; then echo "assessments enabled"; else echo "assessments disabled"; fi; exit 0 ;;
  --master-enable) : >"$STUB_DIR/gk-on"; exit 0 ;;
  --assess)
    for a in "$@"; do app="$a"; done
    if [ ! -f "$STUB_DIR/gk-on" ] && [ "${STUB_GK:-on}" != on ]; then
      echo "$app: accepted" >&2; echo "override=security disabled" >&2; exit 0
    fi
    [ "${STUB_REJECT:-0}" = 1 ] && { echo "$app: rejected" >&2; exit 3; }
    echo "$app: accepted" >&2; echo "source=${STUB_SOURCE:-Apple}" >&2
    echo "origin=Software Signing (Apple Code Signing Certification Authority)" >&2; exit 0 ;;
esac
exit 99
EOF
cat >"$T/bin/codesign" <<'EOF'
#!/bin/sh
for a in "$@"; do app="$a"; done
{
  echo "Executable=$app/Contents/MacOS/Xcode"
  echo "Identifier=${STUB_IDENT:-com.apple.dt.Xcode}"
  echo "Format=app bundle with Mach-O universal (x86_64 arm64)"
  if [ -n "${STUB_AUTH:-}" ]; then echo "Authority=$STUB_AUTH"; else
    echo "Authority=Software Signing"; echo "Authority=Apple Code Signing Certification Authority"; echo "Authority=Apple Root CA"; fi
  echo "TeamIdentifier=${STUB_TEAM:-59GAB85EFG}"
} >&2
EOF
cat >"$T/bin/sudo" <<'EOF'
#!/bin/sh
[ "$1" = -n ] && shift
exec "$@"
EOF
chmod +x "$T/bin/"*

# run NAME [VAR=value ...] -- ARGS...: xcode-app.sh with the stand-ins first on PATH; output in $T/NAME.out
run() {
  local name="$1"; shift
  local vars=()
  last="$name"
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  rm -f "$T/gk-on"
  env PATH="$T/bin:$PATH" STUB_DIR="$T" APPS_DIR="$T/Applications" SPCTL="$T/bin/spctl" CODESIGN="$T/bin/codesign" \
    ${vars[@]+"${vars[@]}"} "$XA" "$@" >"$T/$name.out" 2>&1
  rc=$?
}
out1() { tail -n 1 "$T/$1.out"; }

mkdir -p "$T/Applications"
mkapp "$T/Applications" Xcode_27.app 27.0 27A266a
mkapp "$T/Applications" Xcode_27.1.app 27.1 27A9275
ln -s Xcode_27.app "$T/Applications/Xcode_27.0.app"
mkapp "$T/Applications" Xcode_27.2.app 27.2 27B99   # not the pinned 27B52

echo "== table, key, archive name"
run key27 -- key 27.0;       check "key 27.0 is xcode-app-27.0-27A266a" [ "$(out1 key27)" = xcode-app-27.0-27A266a ]
run key27b -- key 27;        check "27 is the same as 27.0" [ "$(out1 key27b)" = xcode-app-27.0-27A266a ]
run b271 -- pinned-build 27.1; check "27.1 is pinned to 27A9275" [ "$(out1 b271)" = 27A9275 ]
run b272 -- pinned-build 27.2; check "27.2 is pinned to 27B52" [ "$(out1 b272)" = 27B52 ]
run b273 -- pinned-build 27.3; check "27.3 is pinned to 27C47" [ "$(out1 b273)" = 27C47 ]
run keyx -- key 26.4
check "unknown version: fails, names the table" [ "$rc" != 0 ] && has "$T/keyx.out" "docs/VERSIONS.md"
check "unknown version: no key printed" hasnt "$T/keyx.out" "xcode-app-26.4"
run keyxg GITHUB_ACTIONS=true -- key 26.4
check "on GitHub Actions: an ::error:: annotation" has "$T/keyxg.out" "::error::Xcode 26.4 is not in"
run an -- archive-name 27 27A266a zst; check "archive name" [ "$(out1 an)" = Xcode-27.0-27A266a.app.tar.zst ]
run anx -- archive-name 27 27A266a xz; check "archive name: only zst or gz" [ "$rc" != 0 ]

echo "== find and build number"
run find27 -- find 27.0
check "find 27.0: the real Xcode_27.app (symlink resolved)" [ "$rc" = 0 ] && [ "$(out1 find27)" = "$(cd -P "$T/Applications/Xcode_27.app" && pwd)" ]
run find271 -- find 27.1; check "find 27.1: Xcode_27.1.app" [ "$(basename "$(out1 find271)")" = Xcode_27.1.app ]
run find273 -- find 27.3
check "find 27.3 (not installed): fails, lists what is there" [ "$rc" != 0 ] && has "$T/find273.out" "Xcode_27.1.app=27.1"
run findawk PLUTIL_BIN=/nonexistent -- find 27.1
check "find without plutil (XML read with awk)" [ "$rc" = 0 ] && [ "$(basename "$(out1 findawk)")" = Xcode_27.1.app ]
run cb -- check-build "$T/Applications/Xcode_27.app" 27.0
check "check-build: pinned build passes" [ "$rc" = 0 ] && has "$T/cb.out" "build 27A266a, the pinned one"
run cbawk PLUTIL_BIN=/nonexistent -- check-build "$T/Applications/Xcode_27.app" 27
check "check-build without plutil" [ "$rc" = 0 ]
run cbbad -- check-build "$T/Applications/Xcode_27.2.app" 27.2
check "check-build: other build fails clearly" [ "$rc" != 0 ] && has "$T/cbbad.out" "is Xcode build 27B99, but this project pins Xcode 27.2 to build 27B52"
run cbwrong -- check-build "$T/Applications/Xcode_27.1.app" 27.0
check "check-build: 27.1's build for 27.0 fails" [ "$rc" != 0 ]
run cbnone -- check-build "$T/Applications" 27.0
check "check-build: not an Xcode.app" [ "$rc" != 0 ] && has "$T/cbnone.out" "not an Xcode.app"

echo "== verify (spctl, codesign)"
APP="$T/Applications/Xcode_27.app"
run v -- verify "$APP"
check "verify: passes for Apple's signature" [ "$rc" = 0 ]
check "verify: says what was checked and what not" has "$T/v.out" "Checked: Gatekeeper accepted it" && has "$T/v.out" "Not checked: every file's hash"
check "verify: prints the TeamIdentifier it saw" has "$T/v.out" "TeamIdentifier=59GAB85EFG"
run vgk STUB_GK=off -- verify "$APP"
check "verify: Gatekeeper off is turned on, then assessed" [ "$rc" = 0 ] && has "$T/vgk.out" "turning them on"
run vsrc STUB_SOURCE="Notarized Developer ID" -- verify "$APP"
check "verify: a non-Apple source fails" [ "$rc" != 0 ] && has "$T/vsrc.out" "not with an Apple source"
run vrej STUB_REJECT=1 -- verify "$APP"
check "verify: rejected by Gatekeeper fails" [ "$rc" != 0 ] && has "$T/vrej.out" "rejected"
run vteam STUB_TEAM=ABCDE12345 -- verify "$APP"
check "verify: another TeamIdentifier fails and is printed" [ "$rc" != 0 ] && has "$T/vteam.out" "TeamIdentifier=ABCDE12345, but this project expects Apple's Xcode team ID 59GAB85EFG"
run vauth STUB_AUTH="Developer ID Application: Someone" -- verify "$APP"
check "verify: another certificate chain fails" [ "$rc" != 0 ] && has "$T/vauth.out" "not Apple's"
run vid STUB_IDENT=com.example.fake -- verify "$APP"
check "verify: another identifier fails" [ "$rc" != 0 ]

echo "== pack and unpack"
pack_unpack() {   # pack_unpack COMP EXT
  local c="$1" e="$2" a
  run "pack$c" COMPRESS="$c" -- pack "$APP" "$T/cache-$c" 27 27A266a
  a="$T/cache-$c/Xcode-27.0-27A266a.app.tar.$e"
  check "pack ($c): exit 0, archive and .sha256" [ "$rc" = 0 ] && [ -s "$a" ] && [ -s "$a.sha256" ]
  check "pack ($c): prints the archive path last" [ "$(out1 "pack$c")" = "$a" ]
  check "pack ($c): prints the sizes" has "$T/pack$c.out" "Xcode.app on disk:" && has "$T/pack$c.out" "Archive:"
  check "pack ($c): no AppleDouble files" bash -c "! (case $e in zst) zstd -dc '$a';; gz) gzip -dc '$a';; esac) | tar -tf - | grep -q '/\._'"
  run "unpack$c" -- unpack "$T/cache-$c" "$T/out-$c"
  local u="$T/out-$c/Xcode_27.app"
  check "unpack ($c): prints the .app path" [ "$rc" = 0 ] && [ "$(out1 "unpack$c")" = "$u" ]
  check "unpack ($c): SHA-256 checked" has "$T/unpack$c.out" "SHA-256 matches"
  check "unpack ($c): symlink kept as a symlink" [ -L "$u/Contents/Developer/xcode-link" ] && [ "$(readlink "$u/Contents/Developer/xcode-link")" = ../MacOS/Xcode ]
  check "unpack ($c): executable bit kept" [ -x "$u/Contents/MacOS/Xcode" ]
  check "unpack ($c): permissions kept (0640)" [ -n "$(find "$u/Contents/Developer/Platforms/WatchOS.platform/Info.plist" -perm 0640)" ]
  check "unpack ($c): content identical" diff -r "$APP" "$u"
}
pack_unpack gz gz
if command -v zstd >/dev/null; then pack_unpack zst zst; else echo "skip zstd (not installed)"; fi
run packbig COMPRESS=gz CACHE_LIMIT_BYTES=10 -- pack "$APP" "$T/cache-big" 27 27A266a
check "pack: over the cache limit fails, nothing left" [ "$rc" != 0 ] && has "$T/packbig.out" "would not fit" && [ -z "$(ls -A "$T/cache-big")" ]
# A damaged archive: one byte changed
cp -R "$T/cache-gz" "$T/cache-bad"
printf 'X' | dd of="$T/cache-bad/Xcode-27.0-27A266a.app.tar.gz" bs=1 seek=100 conv=notrunc 2>/dev/null
run unbad -- unpack "$T/cache-bad" "$T/out-bad"
check "unpack: damaged archive fails, says to delete the entry" [ "$rc" != 0 ] && has "$T/unbad.out" "does not match the SHA-256" && has "$T/unbad.out" "Actions > Caches"
check "unpack: damaged archive not unpacked" [ ! -e "$T/out-bad" ]
mkdir -p "$T/cache-nosha"; cp "$T/cache-gz/Xcode-27.0-27A266a.app.tar.gz" "$T/cache-nosha/"
run unnosha -- unpack "$T/cache-nosha" "$T/out-nosha"
check "unpack: missing .sha256 fails" [ "$rc" != 0 ] && has "$T/unnosha.out" ".sha256 is missing"
mkdir -p "$T/empty"
run unempty -- unpack "$T/empty" "$T/out-empty"
check "unpack: no archive fails" [ "$rc" != 0 ]

echo; echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
