#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034 # checks are single-quoted on purpose (check ... eval '...' expands them later)
# Tests the pinned downloads and the Docker images with stand-ins (no network, no Docker, no Apple software); on Linux
# or a Mac:
# - pinned-download.sh through fetch-sim.sh and fetch-swift.sh: upstream first; the mirror only when the upstream
#   download fails (not when its checksum is wrong); the same pinned SHA-256 either way; LOOP_LINUX_MIRROR as another
#   base URL or off; which source was used is printed;
# - the pins in the scripts, docs/VERSIONS.md and the mirror URL agree;
# - .github/scripts/no-apple-software.sh: path lists and images (docker stand-in);
# - .github/scripts/loop-image.sh: the tools image's tag, and ensure (base and tools image, the check before each push,
#   the fallback to the base image, LOOP_TOOLS_IMAGE=off, the warning for a private package); Dockerfile.tools.
#   tests/downloads-flow.sh        (KEEP=1 keeps its temporary folder, to look at the outputs)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
for t in tar python3; do command -v "$t" >/dev/null || { echo "skip: $t is not installed"; exit 2; }; done
T="$(mktemp -d)"
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin" "$T/tmp" "$T/www"
pass=0 failed=0 rc=0 last=""
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() {
  failed=$((failed + 1)); echo "FAIL $* (exit $rc)"
  [ -n "$last" ] && [ -f "$T/$last.out" ] && sed 's/^/     | /' "$T/$last.out" | tail -n 12
}
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
asked() { grep -qxF "CURL: $1" "$T/stub.log"; }   # asked URL: curl was asked for exactly that URL
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
# run NAME [VAR=value ...] -- COMMAND...: an empty environment (PATH, HOME, the stand-ins' variables), output in T/NAME.out
run() {
  local name="$1"; shift
  local vars=()
  last="$name"
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  : >"$T/stub.log"
  env -i PATH="$T/bin:$PATH" HOME="$T/home/$name" TMPDIR="$T/tmp" STUB_LOG="$T/stub.log" STUB_DIR="$T" \
    ${vars[@]+"${vars[@]}"} "$@" </dev/null >"$T/$name.out" 2>&1
  rc=$?
}

# --- stand-ins ------------------------------------------------------------------------------------------------------
# curl: serves URLs from T/www/<URL without https://> (missing: exit 22, as curl -f), logs each URL and option -4.
# GitHub Container Registry's token and manifest URLs: public unless STUB_PRIVATE=1.
cat >"$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
out="" url="" four=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    -4) four=" (-4)" ;;
    -H) shift ;;
    http://*|https://*) url="$1" ;;
  esac
  shift
done
echo "CURL: $url" >>"$STUB_LOG"; [ -z "$four" ] || echo "CURL-4: $url" >>"$STUB_LOG"
case "$url" in
  https://ghcr.io/token*) echo '{"token":"anonymous"}'; exit 0 ;;
  https://ghcr.io/v2/*) [ "${STUB_PRIVATE:-0}" = 1 ] && { echo "curl: (22) 401" >&2; exit 22; }; exit 0 ;;
esac
f="$STUB_DIR/www/${url#*://}"
[ -f "$f" ] || { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
if [ -n "$out" ] && [ "$out" != /dev/null ]; then cp "$f" "$out"; else cat "$f"; fi
EOF
cat >"$T/bin/uname" <<'EOF'
#!/bin/sh
case "${1:-}" in -m) echo "${STUB_ARCH:-x86_64}" ;; *) echo Linux ;; esac
EOF
cat >"$T/bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 755 "$T/bin/"*

UP=github.com/x86sim/x86sim/releases/download/v0.17.0
MIRROR=github.com/dabear/loop-linux-build-cache/releases/download/pins-2026-12-17
ASSET=x86sim-0.17.0-x86_64.AppImage
SW_PATH=download.swift.org/swift-6.4.3-release/ubuntu2604/swift-6.4.3-RELEASE
SW_FILE=swift-6.4.3-RELEASE-ubuntu26.04.tar.gz

# A stand-in AppImage: --appimage-extract makes squashfs-root/AppRun
mkdir -p "$T/files"
cat >"$T/files/good.AppImage" <<'EOF'
#!/bin/sh
[ "$1" = --appimage-extract ] || exit 1
mkdir -p squashfs-root && printf '#!/bin/sh\necho stand-in simulator tool\n' >squashfs-root/AppRun && chmod 755 squashfs-root/AppRun
EOF
printf '#!/bin/sh\necho a different file\n' >"$T/files/bad.AppImage"
SIM_PIN="$(sha "$T/files/good.AppImage")"
# A stand-in Swift archive: swift-.../usr/bin/swift
mkdir -p "$T/files/swift-6.4.3-RELEASE-ubuntu26.04/usr/bin"
printf '#!/bin/sh\necho "Swift version 6.4.3 (swift-6.4.3-RELEASE)"\n' >"$T/files/swift-6.4.3-RELEASE-ubuntu26.04/usr/bin/swift"
chmod 755 "$T/files/swift-6.4.3-RELEASE-ubuntu26.04/usr/bin/swift"
(cd "$T/files" && tar -czf good-swift.tar.gz swift-6.4.3-RELEASE-ubuntu26.04 && echo junk | gzip >bad-swift.tar.gz)
SW_PIN="$(sha "$T/files/good-swift.tar.gz")"
printf 'ID=ubuntu\nVERSION_ID="26.04"\n' >"$T/files/os-release-ubuntu"
printf 'ID=debian\nVERSION_ID="13"\n' >"$T/files/os-release-debian"

# serve WHERE FILE NAME: put FILE at T/www/WHERE/NAME; unserve WHERE NAME
serve() { mkdir -p "$T/www/$1" && cp "$2" "$T/www/$1/$3"; }
unserve() { rm -f "$T/www/$1/$2"; }
sums() { mkdir -p "$T/www/$UP" && echo "$(sha "$1")  $ASSET" >"$T/www/$UP/SHA256SUMS"; }

FS=(SIM_SHA256="$SIM_PIN")
fetch_sim_cmd=(bash -c '. "$1/fetch-sim.sh" && fetch_sim && echo "SIM=$SIM" && "$SIM"' _ "$ROOT")

echo "== fetch-sim.sh: upstream, then the mirror"
serve "$UP" "$T/files/good.AppImage" "$ASSET"; sums "$T/files/good.AppImage"
serve "$MIRROR" "$T/files/good.AppImage" "$ASSET"
run sim-up "${FS[@]}" -- "${fetch_sim_cmd[@]}"
check "upstream works: taken from there, checked against the pin and the release's SHA256SUMS, unpacked; mirror not asked" eval '[ "$rc" = 0 ] &&
  has "$T/sim-up.out" "$ASSET: downloaded from upstream (https://$UP/$ASSET); SHA-256 matches the pin" &&
  asked "https://$UP/SHA256SUMS" && ! grep -qF "$MIRROR" "$T/stub.log" && has "$T/sim-up.out" "stand-in simulator tool" &&
  [ "$(cat "$T/home/sim-up/sim/.version")" = v0.17.0 ] && [ ! -e "$T/home/sim-up/sim/$ASSET" ]'

unserve "$UP" "$ASSET"
run sim-mirror "${FS[@]}" -- "${fetch_sim_cmd[@]}"
check "upstream download fails: the mirror, checked against the same pin, and said so" eval '[ "$rc" = 0 ] &&
  has "$T/sim-mirror.out" "Downloading $ASSET from upstream failed (https://$UP/$ASSET); trying the mirror: https://$MIRROR/$ASSET" &&
  has "$T/sim-mirror.out" "$ASSET: downloaded from mirror (https://$MIRROR/$ASSET); SHA-256 matches the pin" &&
  asked "https://$MIRROR/$ASSET" && has "$T/sim-mirror.out" "stand-in simulator tool"'
check "from the mirror: the upstream release's SHA256SUMS is not asked for" eval '! asked "https://$UP/SHA256SUMS"'

serve "$UP" "$T/files/bad.AppImage" "$ASSET"
run sim-badup "${FS[@]}" -- "${fetch_sim_cmd[@]}"
check "upstream file does not match the pin: refused, the mirror is not tried, nothing unpacked" eval '[ "$rc" != 0 ] &&
  has "$T/sim-badup.out" "error: $ASSET from upstream" && has "$T/sim-badup.out" "not the pinned $SIM_PIN: refused" &&
  ! grep -qF "$MIRROR" "$T/stub.log" && [ ! -e "$T/home/sim-badup/sim/squashfs-root" ] && [ ! -e "$T/home/sim-badup/sim/$ASSET" ]'

serve "$UP" "$T/files/good.AppImage" "$ASSET"; sums "$T/files/bad.AppImage"
run sim-badsums "${FS[@]}" -- "${fetch_sim_cmd[@]}"
check "upstream file matches the pin but not the release's SHA256SUMS: refused (as before)" eval '[ "$rc" != 0 ] && [ ! -e "$T/home/sim-badsums/sim/squashfs-root" ]'

unserve "$UP" "$ASSET"; sums "$T/files/good.AppImage"
serve "$MIRROR" "$T/files/bad.AppImage" "$ASSET"
run sim-badmirror "${FS[@]}" -- "${fetch_sim_cmd[@]}"
check "the mirror's file does not match the pin: refused" eval '[ "$rc" != 0 ] && has "$T/sim-badmirror.out" "error: $ASSET from mirror (https://$MIRROR/$ASSET)" &&
  has "$T/sim-badmirror.out" "refused" && [ ! -e "$T/home/sim-badmirror/sim/squashfs-root" ]'

serve "$MIRROR" "$T/files/good.AppImage" "$ASSET"
run sim-off "${FS[@]}" LOOP_LINUX_MIRROR=off -- "${fetch_sim_cmd[@]}"
check "LOOP_LINUX_MIRROR=off: no mirror" eval '[ "$rc" != 0 ] && has "$T/sim-off.out" "no mirror (LOOP_LINUX_MIRROR=off)" && ! grep -qF "$MIRROR" "$T/stub.log"'

serve "example.invalid/my-mirror" "$T/files/good.AppImage" "$ASSET"
run sim-own "${FS[@]}" LOOP_LINUX_MIRROR=https://example.invalid/my-mirror/ -- "${fetch_sim_cmd[@]}"
check "LOOP_LINUX_MIRROR=<base URL>: that mirror (trailing slash or not), same pin" eval '[ "$rc" = 0 ] && asked "https://example.invalid/my-mirror/$ASSET" &&
  ! grep -qF "$MIRROR" "$T/stub.log" && has "$T/sim-own.out" "downloaded from mirror (https://example.invalid/my-mirror/$ASSET); SHA-256 matches the pin"'

run sim-nopin SIM_VER=v0.18.0 -- "${fetch_sim_cmd[@]}"
check "a release without a pinned SHA-256 (another SIM_VER): never from the mirror" eval '[ "$rc" != 0 ] &&
  has "$T/sim-nopin.out" "not tried from the mirror, since no SHA-256 is pinned for it" && ! grep -qF "$MIRROR" "$T/stub.log"'

run sim-pins -- bash -c '. "$1/fetch-sim.sh"; echo "$SIM_SHA256"' _ "$ROOT"
run sim-pins-arm STUB_ARCH=aarch64 -- bash -c '. "$1/fetch-sim.sh"; echo "$ASSET $SIM_SHA256"' _ "$ROOT"
check "default pins: x86Sim 0.17.0 and Arm64Sim 0.16.0.5, as in docs/VERSIONS.md" eval '
  [ "$(cat "$T/sim-pins.out")" = 062efce75951d68cb22ee7e0d739a4c9eddebea075787af0a09dfaccdeb56ee2 ] &&
  [ "$(cat "$T/sim-pins-arm.out")" = "arm64sim-0.16.0.5-aarch64.AppImage 0e6e8ce8f8e141a57132dab63714ca6301a76264f50aed6ddd45e4b13c42d295" ] &&
  has "$ROOT/docs/VERSIONS.md" 062efce75951d68cb22ee7e0d739a4c9eddebea075787af0a09dfaccdeb56ee2 &&
  has "$ROOT/docs/VERSIONS.md" 0e6e8ce8f8e141a57132dab63714ca6301a76264f50aed6ddd45e4b13c42d295'

echo "== fetch-swift.sh: upstream, then the mirror"
SW=(OS_RELEASE="$T/files/os-release-ubuntu" SWIFT_SHA256="$SW_PIN")
fetch_swift_cmd=(bash -c '. "$1/fetch-swift.sh" && fetch_swift && "$SWIFT_DIR/usr/bin/swift"' _ "$ROOT")
serve "$SW_PATH" "$T/files/good-swift.tar.gz" "$SW_FILE"
serve "$MIRROR" "$T/files/good-swift.tar.gz" "$SW_FILE"
run sw-up "${SW[@]}" -- "${fetch_swift_cmd[@]}"
check "Swift from swift.org (IPv4), checked, unpacked to ~/.local/swift-6.4.3; mirror not asked" eval '[ "$rc" = 0 ] &&
  has "$T/sw-up.out" "$SW_FILE: downloaded from upstream (https://$SW_PATH/$SW_FILE); SHA-256 matches the pin" &&
  grep -qxF "CURL-4: https://$SW_PATH/$SW_FILE" "$T/stub.log" && ! grep -qF "$MIRROR" "$T/stub.log" &&
  has "$T/sw-up.out" "Swift version 6.4.3" && [ ! -e "$T/home/sw-up/.local/swift-6.4.3.partial" ] && [ -z "$(ls "$T/tmp")" ]'
mkdir -p "$T/home/sw-again2" && cp -R "$T/home/sw-up/.local" "$T/home/sw-again2/"
run sw-again2 "${SW[@]}" -- bash -c '. "$1/fetch-swift.sh" && fetch_swift' _ "$ROOT"
check "installed already (a home folder that has it, as in the tools image): nothing downloaded" eval '[ "$rc" = 0 ] && [ ! -s "$T/stub.log" ]'

unserve "$SW_PATH" "$SW_FILE"
run sw-mirror "${SW[@]}" -- "${fetch_swift_cmd[@]}"
check "swift.org download fails: from the mirror, same pin, said so" eval '[ "$rc" = 0 ] &&
  has "$T/sw-mirror.out" "trying the mirror: https://$MIRROR/$SW_FILE" && has "$T/sw-mirror.out" "$SW_FILE: downloaded from mirror" &&
  has "$T/sw-mirror.out" "Swift version 6.4.3"'

serve "$SW_PATH" "$T/files/bad-swift.tar.gz" "$SW_FILE"
run sw-bad "${SW[@]}" -- "${fetch_swift_cmd[@]}"
check "swift.org file does not match the pin: refused, no mirror, nothing installed or left behind" eval '[ "$rc" != 0 ] &&
  has "$T/sw-bad.out" "error: $SW_FILE from upstream" && ! grep -qF "$MIRROR" "$T/stub.log" &&
  [ ! -e "$T/home/sw-bad/.local/swift-6.4.3" ] && [ -z "$(ls "$T/tmp")" ]'

unserve "$SW_PATH" "$SW_FILE"
run sw-off "${SW[@]}" LOOP_LINUX_MIRROR=off -- "${fetch_swift_cmd[@]}"
check "swift.org fails and LOOP_LINUX_MIRROR=off: stops, names it" eval '[ "$rc" != 0 ] && has "$T/sw-off.out" "LOOP_LINUX_MIRROR=off" && ! grep -qF "$MIRROR" "$T/stub.log"'

run sw-debian OS_RELEASE="$T/files/os-release-debian" -- "${fetch_swift_cmd[@]}"
check "a system without a pinned Swift: fetch_swift says so, downloads nothing" eval '[ "$rc" != 0 ] && has "$T/sw-debian.out" "no pinned Swift for x86_64 debian-13" && [ ! -s "$T/stub.log" ]'

run sw-pins OS_RELEASE="$T/files/os-release-ubuntu" -- bash -c '. "$1/fetch-swift.sh"; echo "$SWIFT_PLATFORM $SWIFT_FILE $SWIFT_SHA256"' _ "$ROOT"
check "default pin for Ubuntu 26.04 x86-64, as in docs/VERSIONS.md" eval '
  [ "$(cat "$T/sw-pins.out")" = "ubuntu2604 ubuntu26.04 0e408a922a6f00955cbc61ef7a1c40cee3bdbbecb7d50b98ad9aa3b943045613" ] &&
  for p in 0e408a922a6f00955cbc61ef7a1c40cee3bdbbecb7d50b98ad9aa3b943045613 5113532a8a9a915fb492c070270ae56eec9e2519f25f94e4742514320a8276b4 49b07ec01f262f6f981cb8efd24dfa2fdb972746cdfa4edb8ebd9d4e4ec4b780; do
    has "$ROOT/docs/VERSIONS.md" "$p" && has "$ROOT/fetch-swift.sh" "$p" || exit 1; done'
check "the mirror's release is named in docs/VERSIONS.md" eval 'has "$ROOT/docs/VERSIONS.md" "https://$MIRROR" && has "$ROOT/pinned-download.sh" "https://$MIRROR"'
check "setup-linux.sh takes Swift from fetch-swift.sh (no download of its own)" eval 'has "$ROOT/setup-linux.sh" "fetch_swift || exit 1" && hasnt "$ROOT/setup-linux.sh" "download.swift.org" && ! grep -qE "curl +-" "$ROOT/setup-linux.sh"'

echo "== no-apple-software.sh"
NA="$ROOT/.github/scripts/no-apple-software.sh"
printf '%s\n' etc/os-release opt/loop-linux-build/get-xcode.sh opt/loop-linux-build/find-xcode.sh \
  home/builder/sim/squashfs-root/AppRun home/builder/.local/swift-6.4.3/usr/bin/swift home/builder/.local/bin/xtool \
  home/builder/.local/share/x86sim-dev/swift-frontend/usr/bin/swift-frontend usr/share/doc/libimobiledevice6/copyright \
  >"$T/clean.txt"
na_list() { run "$1" -- bash -c 'bash "$1" list <"$2"' _ "$NA" "$2"; }   # na_list NAME FILE: the check on that list
na_list na-clean "$T/clean.txt"
check "a clean list passes (scripts named after Xcode are not Xcode)" eval '[ "$rc" = 0 ] && has "$T/na-clean.out" "No Apple software found"'
for p in home/builder/xcode/Xcode_27.0.xip "Applications/Xcode_27.app/Contents/Info.plist" ./xcode/Xcode.app/ \
         "home/builder/.local/share/x86sim/runtimes/iOS 27.0.simruntime/Contents/Info.plist" \
         home/builder/rt/RuntimeRoot/usr/lib/libobjc.dylib \
         "home/builder/.swiftpm/swift-sdks/darwin.artifactbundle/info.json" \
         "x/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.0.sdk/SDKSettings.json" \
         x/WatchSimulator.sdk/usr home/builder/.cache/xtool/darwin-sdk-27.0 home/builder/xcode-apple-sdk-src/Contents \
         home/builder/.local/share/x86sim/applesim/SimulatorHID home/builder/.local/share/x86sim/devicemodels/duo.usdz; do
  { cat "$T/clean.txt"; echo "$p"; } >"$T/list.txt"
  na_list na-bad "$T/list.txt"
  check "found: $p" eval '[ "$rc" = 1 ] && has "$T/na-bad.out" "::error::Apple software found (1 paths)" && has "$T/na-bad.out" "$p"'
done

# docker stand-in: a registry in T/registry, images built and pushed, `export` a tar of T/rootfs/<good|bad>
mkdir -p "$T/registry" "$T/rootfs/good/home/builder/.local/bin" "$T/rootfs/bad/home/builder/xcode/Xcode.app/Contents"
: >"$T/rootfs/good/home/builder/.local/bin/xtool"; : >"$T/rootfs/bad/home/builder/xcode/Xcode.app/Contents/Info.plist"
cat >"$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "DOCKER: $*" >>"$STUB_LOG"
key() { printf '%s' "$1" | tr '/:' '__'; }
case "$1" in
  login) cat >/dev/null; exit 0 ;;
  manifest) [ -e "$STUB_DIR/registry/$(key "$3")" ]; exit $? ;;
  build)
    case "$*" in *Dockerfile.tools*) [ "${STUB_TOOLS_BUILD_FAIL:-0}" = 1 ] && { echo "build failed" >&2; exit 1; } ;; esac
    exit 0 ;;
  create) echo "$2" >"$STUB_DIR/created"; echo cid0123; exit 0 ;;
  export)
    which=good
    case "$(cat "$STUB_DIR/created")" in *"${STUB_BAD_IMAGE:-no image is bad}"*) which=bad ;; esac
    tar -cf - -C "$STUB_DIR/rootfs/$which" .; exit $? ;;
  rm) exit 0 ;;
  push) : >"$STUB_DIR/registry/$(key "${@: -1}")"; exit 0 ;;
  pull) exit 0 ;;
esac
exit 99
EOF
chmod 755 "$T/bin/docker"
run na-image -- bash "$NA" image ghcr.io/someone/loop-linux-build:tools-0
check "image: every path of the image checked (docker export), nothing in it run" eval '[ "$rc" = 0 ] && grep -qxF "DOCKER: export cid0123" "$T/stub.log" &&
  grep -qF "DOCKER: create ghcr.io/someone/loop-linux-build:tools-0" "$T/stub.log" && ! grep -q "^DOCKER: run" "$T/stub.log" && grep -q "^DOCKER: rm -f cid0123" "$T/stub.log"'
run na-image-bad STUB_BAD_IMAGE=tools -- bash "$NA" image ghcr.io/someone/loop-linux-build:tools-0
check "image with Xcode.app in it: fails, names it" eval '[ "$rc" = 1 ] && has "$T/na-image-bad.out" "home/builder/xcode/Xcode.app"'

echo "== loop-image.sh: the tools image"
mkdir "$T/proj" && (cd "$ROOT" && tar -cf - --exclude ./.git --exclude ./out .) | tar -xf - -C "$T/proj"
LI="$T/proj/.github/scripts/loop-image.sh"
run tt1 -- bash "$LI" tools-tag; TT1="$(cat "$T/tt1.out")"
run tt2 -- bash "$ROOT/.github/scripts/loop-image.sh" tools-tag
check "tools tag: tools-<16 hex digits>, the same for the same files" eval '[[ "$TT1" =~ ^tools-[0-9a-f]{16}$ ]] && [ "$(cat "$T/tt2.out")" = "$TT1" ]'
echo "# docs" >>"$T/proj/README.md"; run tt3 -- bash "$LI" tools-tag
check "a change to the docs does not change it" [ "$(cat "$T/tt3.out")" = "$TT1" ]
echo "# changed" >>"$T/proj/Dockerfile.tools"; run tt4 -- bash "$LI" tools-tag
check "a change to Dockerfile.tools does" [ "$(cat "$T/tt4.out")" != "$TT1" ]
echo "# changed" >>"$T/proj/prepare-tools.sh"; run tt5 -- bash "$LI" tools-tag; run tag5 -- bash "$LI" tag
check "a change to a script in the base image changes both tags" eval '[ "$(cat "$T/tt5.out")" != "$(cat "$T/tt4.out")" ] && [ "$(cat "$T/tag5.out")" != "$(bash "$ROOT/.github/scripts/loop-image.sh" tag)" ]'
check "Dockerfile.tools: on the base image, copies nothing, runs prepare-tools.sh as builder" eval '
  grep -qxF "FROM \${BASE_IMAGE}" "$ROOT/Dockerfile.tools" && ! grep -qE "^(COPY|ADD)" "$ROOT/Dockerfile.tools" &&
  grep -qxF "USER builder" "$ROOT/Dockerfile.tools" && grep -qxF "RUN bash ./prepare-tools.sh" "$ROOT/Dockerfile.tools"'
check "prepare-tools.sh: no Xcode step (no dev setup sdk, no applesim, no runtime fetch)" eval '! grep -vE "^ *#" "$ROOT/prepare-tools.sh" | grep -qE "setup sdk|applesim|runtime fetch|XCODE_SRC"'

# ensure, with the docker stand-in
REG=ghcr.io/someone/loop-linux-build
BASE="$REG:$(bash "$ROOT/.github/scripts/loop-image.sh" tag)"; TOOLS="$REG:$(bash "$ROOT/.github/scripts/loop-image.sh" tools-tag)"
EN=(GITHUB_REPOSITORY_OWNER=Someone GH_TOKEN=token GITHUB_OUTPUT="$T/gh-out")
key() { printf '%s' "$1" | tr '/:' '__'; }
ensure() { rm -f "$T/gh-out"; run "$@" -- bash "$ROOT/.github/scripts/loop-image.sh" ensure; }
pushed() { grep -qxF "DOCKER: push -q $1" "$T/stub.log"; }
out() { grep -qxF "$1" "$T/gh-out"; }

rm -f "$T/registry/"*
ensure en-new "${EN[@]}"
check "nothing in the registry: base image built, checked, pushed; then the tools image on it, checked, pushed" eval '[ "$rc" = 0 ] &&
  pushed "$BASE" && pushed "$TOOLS" && grep -qF "build --network host --build-arg BASE_IMAGE=$BASE" "$T/stub.log" &&
  grep "^DOCKER: build" "$T/stub.log" | grep -F "Dockerfile.tools" | grep -qF -- "-t $TOOLS" &&
  [ "$(grep -c "^DOCKER: export" "$T/stub.log")" = 2 ] && out "image=$BASE" && out "built=true" && out "tools_image=$TOOLS" && out "tools_built=true"'
line() { grep -nF -- "$1" "$T/stub.log" | head -n 1 | cut -d: -f1; }   # line WHAT: its first line number in the log
check "the order: each image checked before it is pushed" eval '[ "$(line "DOCKER: create $BASE")" -lt "$(line "DOCKER: push -q $BASE")" ] &&
  [ "$(line "DOCKER: create $TOOLS")" -lt "$(line "DOCKER: push -q $TOOLS")" ]'
ensure en-both "${EN[@]}"
check "both in the registry: nothing built or pushed" eval '[ "$rc" = 0 ] && ! grep -q "^DOCKER: build" "$T/stub.log" && ! grep -q "^DOCKER: push" "$T/stub.log" &&
  out "built=false" && out "tools_image=$TOOLS" && out "tools_built=false"'
rm -f "$T/registry/$(key "$TOOLS")"
ensure en-fail "${EN[@]}" STUB_TOOLS_BUILD_FAIL=1
check "the tools image does not build: a warning, no push, tools_image empty (the build uses the base image)" eval '[ "$rc" = 0 ] &&
  has "$T/en-fail.out" "::warning::The tools image did not build" && ! pushed "$TOOLS" && out "tools_image=" && out "image=$BASE"'
ensure en-apple "${EN[@]}" STUB_BAD_IMAGE=tools-
check "Apple software in the tools image: the job fails, the image is not pushed" eval '[ "$rc" != 0 ] &&
  has "$T/en-apple.out" "::error::Apple software found" && ! pushed "$TOOLS"'
rm -f "$T/registry/"*
ensure en-apple-base "${EN[@]}" STUB_BAD_IMAGE="$BASE"
check "Apple software in the base image: fails before any push" eval '[ "$rc" != 0 ] && ! grep -q "^DOCKER: push" "$T/stub.log"'
ensure en-off "${EN[@]}" LOOP_TOOLS_IMAGE=off
check "LOOP_TOOLS_IMAGE=off: only the base image" eval '[ "$rc" = 0 ] && pushed "$BASE" && ! pushed "$TOOLS" && hasnt "$T/stub.log" "Dockerfile.tools" && out "tools_image="'
ensure en-private "${EN[@]}" STUB_PRIVATE=1
check "a private package: a warning that says how to make it public" eval '[ "$rc" = 0 ] && has "$T/en-private.out" "::warning::$BASE cannot be pulled without logging in" && has "$T/en-private.out" "Make it public"'
ensure en-public "${EN[@]}"
check "public: no such warning; checked anonymously (no token sent to the check)" eval '[ "$rc" = 0 ] && hasnt "$T/en-public.out" "cannot be pulled without logging in" &&
  grep -qF "CURL: https://ghcr.io/token?scope=repository:someone/loop-linux-build:pull" "$T/stub.log"'

echo "== build-loop.yml uses the tools image"
WF="$ROOT/.github/workflows/build-loop.yml"
check "build job: the tools image, else the base image; no volume" eval 'has "$WF" "LOOP_IMAGE: \${{ needs.image.outputs.tools_image || needs.image.outputs.image }}" && has "$WF" "LOOP_VOLUME: none"'
check "image job: passes tools_image on, and LOOP_TOOLS_IMAGE from the repository variable" eval 'has "$WF" "tools_image: \${{ steps.image.outputs.tools_image }}" && has "$WF" "LOOP_TOOLS_IMAGE: \${{ vars.LOOP_TOOLS_IMAGE }}"'

echo; echo "passed $pass, failed $failed"
[ "$failed" = 0 ]
