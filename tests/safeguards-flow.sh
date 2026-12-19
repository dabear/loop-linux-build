#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034 # checks are single-quoted on purpose (check ... eval '...' expands them later)
# Tests the CI and safeguard logic with stand-ins (no Docker, no network, no Apple software); on Linux or a Mac:
# - safety.sh: the safety note, SAFETY-NOTICE.txt, the check for signing files in the project folder;
# - build-loop.sh with an x86sim stand-in: the note at start and end, the build details recorded in the app through
#   loop-fixes.sh's hook in Loop's capture-build-details.sh, and Loop's unit tests (off, run, failing, skipped, and the
#   gate before a device build);
# - build-in-docker.sh with a docker stand-in: a prebuilt LOOP_IMAGE (no docker build), pulling it, the local build,
#   the refusal when signing files are in the project folder;
# - get.sh with a local repository: the latest release tag, main without tags, LOOP_LINUX_BUILD_REF, updates;
# - .github/scripts/loop-image.sh tag; the workflows' cache check and summary steps, run from the YAML.
#   tests/safeguards-flow.sh        (KEEP=1 keeps its temporary folder, to look at the outputs)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
for t in git python3 tar; do command -v "$t" >/dev/null || { echo "skip: $t is not installed"; exit 2; }; done
T="$(mktemp -d)"
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin"
pass=0 failed=0 rc=0 last=""
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() {
  failed=$((failed + 1)); echo "FAIL $* (exit $rc)"
  [ -n "$last" ] && [ -f "$T/$last.out" ] && sed 's/^/     | /' "$T/$last.out" | tail -n 12
}
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
count() { grep -cF -- "$2" "$1"; }
# run NAME [VAR=value ...] -- COMMAND...: an empty environment (PATH, HOME, the stand-ins' variables), output in T/NAME.out
run() {
  local name="$1"; shift
  local vars=()
  last="$name"
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  env -i PATH="$T/bin:$PATH" HOME="$T/home" TMPDIR="$T/tmp" STUB_LOG="$T/stub.log" STUB_DIR="$T" \
    ${vars[@]+"${vars[@]}"} "$@" </dev/null >"$T/$name.out" 2>&1
  rc=$?
}
mkdir -p "$T/home/.local/bin" "$T/home/sim" "$T/tmp"
: >"$T/stub.log"

# --- stand-ins ------------------------------------------------------------------------------------------------------
cat >"$T/bin/uname" <<'EOF'
#!/bin/sh
case "${1:-}" in -m) echo x86_64 ;; *) echo Linux ;; esac
EOF
cat >"$T/bin/swift" <<'EOF'
#!/bin/sh
echo "Swift version 6.4.3 (swift-6.4.3-RELEASE)"
EOF
cat >"$T/bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
ln -s "$ROOT/tools/plutil" "$T/home/.local/bin/plutil"
printf 'export PATH="$HOME/.local/bin:$PATH"\n' >"$T/home/.loop-linux-env"
echo v0.17.0 >"$T/home/sim/.version"
# x86sim: `dev build` makes a Loop.app with an empty BuildDetails.plist and runs Loop's capture-build-details.sh the way
# the build's script phase does; `tool xcodebuild ... test` passes or fails (STUB_TEST_RC); everything else succeeds.
cat >"$T/AppRun" <<'EOF'
#!/usr/bin/env bash
echo "X86SIM: $*" >>"$STUB_LOG"
case "$1" in
  dev)
    src="$3" p="$STUB_DIR/products"; app="$p/Loop.app"
    rm -rf "$p"; mkdir -p "$app"
    python3 -I -c 'import plistlib, sys
plistlib.dump({"CFBundleIdentifier": "com.linuxbuild.loopkit.Loop"}, open(sys.argv[1] + "/Info.plist", "wb"))
plistlib.dump({}, open(sys.argv[1] + "/BuildDetails.plist", "wb"))' "$app"
    (cd "$src/Loop" && BUILT_PRODUCTS_DIR="$p" CONTENTS_FOLDER_PATH=Loop.app XCODE_PRODUCT_BUILD_VERSION=27A266a \
      bash Scripts/capture-build-details.sh) || exit 1
    echo "$app" ;;
  tool)
    case " $* " in *" test "*) echo "Executed 3 tests, with 0 failures"; exit "${STUB_TEST_RC:-0}" ;; esac
    echo "device build stand-in: stops here"; exit 1 ;;
esac
exit 0
EOF
chmod 755 "$T/bin/"* "$T/AppRun"

# A LoopWorkspace with a minimal Loop/Scripts/capture-build-details.sh (the parts the hook relies on, and `popd .`)
WS="$T/LoopWorkspace"
mkdir -p "$WS/Loop/Scripts"
cat >"$WS/Loop/Scripts/capture-build-details.sh" <<'EOF'
#!/bin/sh -e
info_plist_path="${BUILT_PRODUCTS_DIR}/${CONTENTS_FOLDER_PATH}/BuildDetails.plist"
xcode_build_version=${XCODE_PRODUCT_BUILD_VERSION:-unknown}
pushd . > /dev/null
popd . > /dev/null
plutil -replace com-loopkit-Loop-xcode-version -string "${xcode_build_version}" "${info_plist_path}"
echo "BuildDetails.plist has been updated at: ${info_plist_path}"
EOF
git -C "$WS" init -q -b main && git -C "$WS" add -A \
  && git -C "$WS" -c user.name=test -c user.email=test@example.invalid commit -qm "test workspace" || exit 1
WS_COMMIT="$(git -C "$WS" rev-parse HEAD)"
plist() { python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get(sys.argv[2], ""))' "$@"; }

echo "== safety.sh"
run notice -- bash -c ". '$ROOT/safety.sh'; safety_notice"
check "the note: two lines, toolchain not validated, test it, not medical advice, care team" eval '[ "$(wc -l <"$T/notice.out")" -eq 2 ] &&
  has "$T/notice.out" "neither Apple nor LoopKit has validated" && has "$T/notice.out" "Test it before you rely on it" &&
  has "$T/notice.out" "not medical advice" && has "$T/notice.out" "talk to your care team"'
run notice-shown SAFETY_NOTICE_SHOWN=1 -- bash -c ". '$ROOT/safety.sh'; safety_notice"
check "SAFETY_NOTICE_SHOWN=1: not printed again" [ ! -s "$T/notice-shown.out" ]
mkdir -p "$T/sf"
run notice-file -- bash -c ". '$ROOT/safety.sh'; safety_file '$T/sf' device"
check "SAFETY-NOTICE.txt, with the device paragraph for a device build" eval 'has "$T/sf/SAFETY-NOTICE.txt" "not medical advice" && has "$T/sf/SAFETY-NOTICE.txt" "signed build for a real iPhone"'
mkdir -p "$T/p1/out" "$T/p1/.git" && : >"$T/p1/out/Loop.ipa" && : >"$T/p1/.git/x.p12" && : >"$T/p1/build.sh"
run clean-dir -- bash -c ". '$ROOT/safety.sh'; check_no_signing_files '$T/p1'"
check "no signing files: passes (out/ and .git are not searched)" [ "$rc" = 0 ]
mkdir -p "$T/p1/tools" && : >"$T/p1/tools/cert.p12"
run p12 -- bash -c ". '$ROOT/safety.sh'; check_no_signing_files '$T/p1'"
check "a .p12 anywhere in the project folder is refused, by name" eval '[ "$rc" != 0 ] && has "$T/p12.out" "tools/cert.p12" && has "$T/p12.out" "copied into the Docker image"'
rm "$T/p1/tools/cert.p12" && mkdir -p "$T/p1/loop-signing"
run sdir -- bash -c ". '$ROOT/safety.sh'; check_no_signing_files '$T/p1'"
check "a signing folder is refused" eval '[ "$rc" != 0 ] && has "$T/sdir.out" "loop-signing"'
for pat in '*.p12' '*.mobileprovision' '*.ipa' 'cert.password' 'signing/'; do
  check "the project's .gitignore and .dockerignore exclude $pat" eval "grep -qF -- '$pat' '$ROOT/.gitignore' && grep -qF -- '${pat%/}' '$ROOT/.dockerignore'"
done

echo "== build-loop.sh: the note, build details, Loop's tests (x86sim stand-in)"
GHA=(GITHUB_ACTIONS=true GITHUB_SERVER_URL=https://github.example GITHUB_REPOSITORY=someone/loop-linux-build GITHUB_RUN_ID=4242)
BL=(SIM="$T/AppRun" LOOP_WORKSPACE="$WS" LOOP_BRANCH=main BUILD_ONLY=1 OUT="$T/out")
run sim "${BL[@]}" "${GHA[@]}" -- "$ROOT/build-loop.sh"
o="$T/sim.out" bd="$T/products/Loop.app/BuildDetails.plist"
check "a simulator build succeeds and packs the app" eval '[ "$rc" = 0 ] && [ -s "$T/out/Loop.app.tar.gz" ]'
check "the note at the start and at the end" eval '[ "$(count "$o" "!! This Loop was built with a toolchain")" = 2 ] &&
  head -n 3 "$o" | grep -qF "!! This Loop was built" && tail -n 2 "$o" | grep -qF "not medical advice"'
check "SAFETY-NOTICE.txt next to the results" has "$T/out/SAFETY-NOTICE.txt" "not medical advice"
check "loop-fixes.sh: popd . fixed, the build-details hook added once" eval 'has "$o" "popd . -> popd" && [ "$(count "$T/home/src/LoopWorkspace/Loop/Scripts/capture-build-details.sh" "# loop-linux-build: build details")" = 1 ]'
check "the app records the toolchain: x86Sim and Swift versions" eval '[ "$(plist "$bd" loop-linux-build-toolchain)" = "x86Sim v0.17.0, Swift 6.4.3" ]'
check "the app records the workspace URL, branch and full commit" eval '[ "$(plist "$bd" loop-linux-build-workspace-url)" = "$WS" ] &&
  [ "$(plist "$bd" loop-linux-build-workspace-branch)" = main ] && [ "$(plist "$bd" loop-linux-build-workspace-commit)" = "$WS_COMMIT" ]'
check "the app records the build date and the GitHub run" eval 'plist "$bd" loop-linux-build-date | grep -qE "^20[0-9]{2}-[0-9]{2}-[0-9]{2}T" &&
  [ "$(plist "$bd" loop-linux-build-ci-run)" = "https://github.example/someone/loop-linux-build/actions/runs/4242" ]'
check "Loop's own keys: workspace branch filled in, the toolchain added to the Xcode version" eval '[ "$(plist "$bd" com-loopkit-LoopWorkspace-git-branch)" = main ] &&
  [ "$(plist "$bd" com-loopkit-Loop-xcode-version)" = "27A266a (Linux: x86Sim v0.17.0, Swift 6.4.3)" ]'
check "nothing visible changes: the app's Info.plist is untouched" eval '[ "$(plist "$T/products/Loop.app/Info.plist" CFBundleDisplayName)" = "" ] && [ "$(plist "$T/products/Loop.app/Info.plist" CFBundleName)" = "" ]'
check "the recorded details are printed" has "$o" "loop-linux-build-workspace-commit = $WS_COMMIT"
check "the details file is hidden from git status" eval '[ -z "$(git -C "$T/home/src/LoopWorkspace" status --porcelain --untracked-files=all -- .loop-linux-build-details)" ]'
check "tests off by default, and said so" eval 'has "$T/out/loop-tests.txt" "not run: off by default" && ! grep -q " test " "$T/stub.log"'
run sim-again "${BL[@]}" -- "$ROOT/build-loop.sh"
check "a second run: the hook is not added twice, no CI run recorded outside CI" eval '[ "$rc" = 0 ] &&
  [ "$(count "$T/home/src/LoopWorkspace/Loop/Scripts/capture-build-details.sh" "# loop-linux-build: build details")" = 1 ] &&
  [ "$(plist "$bd" loop-linux-build-ci-run)" = "" ]'
run sim-shown "${BL[@]}" SAFETY_NOTICE_SHOWN=1 -- "$ROOT/build-loop.sh"
check "inside the container (SAFETY_NOTICE_SHOWN=1) the outer script prints the note" hasnt "$T/sim-shown.out" "!! This Loop"

: >"$T/stub.log"
run tests "${BL[@]}" LOOP_TESTS=1 -- "$ROOT/build-loop.sh"
check "LOOP_TESTS=1: the phone is started, LoopTests and LoopKitTests run in it" eval '[ "$rc" = 0 ] &&
  grep "^X86SIM: tool xcodebuild test" "$T/stub.log" | grep -F -- "-destination platform=iOS Simulator,name=loop" | grep -F -- "-only-testing:LoopTests -only-testing:LoopKitTests" | grep -qF "MAIN_APP_BUNDLE_IDENTIFIER=com.linuxbuild.loopkit" &&
  grep -q "^X86SIM: start loop" "$T/stub.log" && has "$T/out/loop-tests.txt" "passed (LoopTests LoopKitTests)" && [ -s "$T/out/test.log" ]'
run tests-fail "${BL[@]}" LOOP_TESTS=1 STUB_TEST_RC=1 -- "$ROOT/build-loop.sh"
check "failing tests fail the run; the app is still there; loop-tests.txt says FAILED" eval '[ "$rc" != 0 ] &&
  has "$T/tests-fail.out" "Loop'"'"'s tests failed" && [ -s "$T/out/Loop.app.tar.gz" ] && has "$T/out/loop-tests.txt" "FAILED"'
: >"$T/stub.log"
run tests-skip "${BL[@]}" LOOP_TESTS=1 SKIP_LOOP_TESTS=1 -- "$ROOT/build-loop.sh"
check "SKIP_LOOP_TESTS=1: not run, and said so" eval '[ "$rc" = 0 ] && has "$T/out/loop-tests.txt" "SKIPPED: SKIP_LOOP_TESTS=1" && has "$T/tests-skip.out" "SKIPPED" && ! grep -q " test " "$T/stub.log"'

# The gate before a device build. The signing inputs only need to pass the input checks: the build stops before signing.
S="$T/signing"
mkdir -m 700 "$S" "$S/profiles" && (umask 077 && echo x >"$S/cert.p12" && echo pw >"$S/cert.password" && echo x >"$S/profiles/a.mobileprovision")
DEV=(BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR="$S" TEAM_ID=TESTA12345)
: >"$T/stub.log"
run gate "${BL[@]}" "${DEV[@]}" LOOP_TESTS=1 STUB_TEST_RC=1 -- "$ROOT/build-loop.sh"
check "device build, LOOP_TESTS=1, failing tests: no device build is made" eval '[ "$rc" != 0 ] &&
  has "$T/gate.out" "no device build was made, because Loop'"'"'s tests did not pass" && ! grep -q "^X86SIM: tool xcodebuild .*-configuration Release" "$T/stub.log"'
: >"$T/stub.log"
run gate-skip "${BL[@]}" "${DEV[@]}" LOOP_TESTS=1 SKIP_LOOP_TESTS=1 -- "$ROOT/build-loop.sh"
check "device build, SKIP_LOOP_TESTS=1: said so, the device build goes ahead" eval 'has "$T/gate-skip.out" "SKIPPED: SKIP_LOOP_TESTS=1" &&
  grep -q "^X86SIM: tool xcodebuild .*-configuration Release" "$T/stub.log" && ! grep -q " test " "$T/stub.log"'
: >"$T/stub.log"
run gate-off "${BL[@]}" "${DEV[@]}" -- "$ROOT/build-loop.sh"
check "device build by default: the gate is off, said so, no test run" eval 'has "$T/gate-off.out" "not run: off by default" && ! grep -q " test " "$T/stub.log" && has "$T/out/SAFETY-NOTICE.txt" "signed build for a real iPhone"'
check "device builds: MAIN_APP_BUNDLE_IDENTIFIER written once to LoopConfigOverride.xcconfig, also after several runs" eval '[ "$(grep -cxF "MAIN_APP_BUNDLE_IDENTIFIER = com.TESTA12345.loopkit" "$T/home/src/LoopWorkspace/LoopConfigOverride.xcconfig")" = 1 ] &&
  [ "$(grep -cxF "// >>> loop-linux-build device build" "$T/home/src/LoopWorkspace/LoopConfigOverride.xcconfig")" = 1 ]'

echo "== build-in-docker.sh: prebuilt image, local build, signing files (docker stand-in)"
cat >"$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "DOCKER: $*" >>"$STUB_LOG"
case "$1" in
  info) [ "${2:-}" = --format ] && echo "$STUB_DIR"; exit 0 ;;
  image) [ "${STUB_IMAGE_PRESENT:-0}" = 1 ]; exit $? ;;
  pull|build|rm|stop) exit 0 ;;
  run) echo container-id; exit 0 ;;
  logs) [ "${2:-}" = -f ] && echo "== (container output)"; exit 0 ;;
  wait) echo 0; exit 0 ;;
  cp) mkdir -p "$3" && echo app >"$3/Loop.app.tar.gz" && echo "abc1234 test" >"$3/revision.txt"; exit 0 ;;
esac
exit 99
EOF
chmod 755 "$T/bin/docker"
mkdir "$T/proj" && (cd "$ROOT" && tar -cf - --exclude ./.git --exclude ./out .) | tar -xf - -C "$T/proj"
: >"$T/Xcode.xip"
IMG=ghcr.io/someone/loop-linux-build:0123456789abcdef
: >"$T/stub.log"
run prebuilt XCODE_SRC="$T/Xcode.xip" LOOP_IMAGE="$IMG" STUB_IMAGE_PRESENT=1 "${GHA[@]}" -- "$T/proj/build-in-docker.sh"
check "LOOP_IMAGE: no docker build; the container runs that image" eval '[ "$rc" = 0 ] && ! grep -q "^DOCKER: build" "$T/stub.log" &&
  ! grep -q "^DOCKER: pull" "$T/stub.log" && grep "^DOCKER: run" "$T/stub.log" | grep -qE " $IMG\$"'
check "the note before and after the build; not again inside the container" eval '[ "$(count "$T/prebuilt.out" "!! This Loop was built")" = 2 ] &&
  grep "^DOCKER: run" "$T/stub.log" | grep -qF -- "-e SAFETY_NOTICE_SHOWN=1"'
check "the GitHub run link is passed into the container (for the app's build details)" eval 'grep "^DOCKER: run" "$T/stub.log" | grep -qF -- "-e CI_RUN_URL" && grep -qF "CI_RUN_URL" "$T/proj/build-in-docker.sh"'
check "LOOP_TESTS and SKIP_LOOP_TESTS are passed into the container" eval 'grep "^DOCKER: run" "$T/stub.log" | grep -F -- "-e LOOP_TESTS" | grep -qF -- "-e SKIP_LOOP_TESTS"'
check "LOOP_LINUX_MIRROR is passed into the container; the home folder is the volume loop-linux-home by default" eval 'grep "^DOCKER: run" "$T/stub.log" | grep -F -- "-e LOOP_LINUX_MIRROR" | grep -qF -- "-v loop-linux-home:/home/builder"'
: >"$T/stub.log"
run novolume XCODE_SRC="$T/Xcode.xip" LOOP_IMAGE="$IMG" STUB_IMAGE_PRESENT=1 LOOP_VOLUME=none -- "$T/proj/build-in-docker.sh"
check "LOOP_VOLUME=none: no volume (the image's home folder is used in place), and said so" eval '[ "$rc" = 0 ] && grep "^DOCKER: run" "$T/stub.log" | grep -qE " $IMG\$" &&
  ! grep "^DOCKER: run" "$T/stub.log" | grep -qF ":/home/builder" && has "$T/novolume.out" "no volume: LOOP_VOLUME=none"'
: >"$T/stub.log"
run pull XCODE_SRC="$T/Xcode.xip" LOOP_IMAGE="$IMG" -- "$T/proj/build-in-docker.sh"
check "LOOP_IMAGE not here yet: pulled, not built" eval '[ "$rc" = 0 ] && grep -qF "DOCKER: pull -q $IMG" "$T/stub.log" && ! grep -q "^DOCKER: build" "$T/stub.log"'
: >"$T/stub.log"
run local XCODE_SRC="$T/Xcode.xip" -- "$T/proj/build-in-docker.sh"
check "without LOOP_IMAGE: built here as loop-linux-build, as before" eval '[ "$rc" = 0 ] && grep -qF "DOCKER: build -q --network host -t loop-linux-build $T/proj" "$T/stub.log" &&
  grep "^DOCKER: run" "$T/stub.log" | grep -qE " loop-linux-build\$"'
mkdir -p "$T/proj/my-signing" && : >"$T/proj/my-signing/cert.p12"
: >"$T/stub.log"
run refuse XCODE_SRC="$T/Xcode.xip" -- "$T/proj/build-in-docker.sh"
check "signing files in the project folder: refused before docker build" eval '[ "$rc" != 0 ] && has "$T/refuse.out" "my-signing/cert.p12" && ! grep -q "^DOCKER: build" "$T/stub.log" && ! grep -q "^DOCKER: run" "$T/stub.log"'
rm -rf "$T/proj/my-signing"

echo "== get.sh: which version of the scripts"
O="$T/origin"
mkdir -p "$O" && git -C "$O" init -q -b main
commit() {   # commit MESSAGE: a commit in the origin repository, printed as its short hash
  printf '#!/bin/sh\necho "RAN $(cd "$(dirname "$0")" && git rev-parse --short HEAD)"\n' >"$O/build-in-docker.sh"
  cp "$O/build-in-docker.sh" "$O/run-on-linux.sh"; chmod 755 "$O/build-in-docker.sh" "$O/run-on-linux.sh"
  echo "$1" >"$O/version.txt"
  git -C "$O" add -A && git -C "$O" -c user.name=test -c user.email=test@example.invalid commit -qm "$1" && git -C "$O" rev-parse --short HEAD
}
C1="$(commit one)"
run notag DIR="$T/clone0" LOOP_LINUX_BUILD_REPO="$O" -- bash "$ROOT/get.sh"
check "no release tag yet: main, and says so" eval '[ "$rc" = 0 ] && has "$T/notag.out" "No release of these scripts is tagged yet: using the main branch" && has "$T/notag.out" "RAN $C1"'
git -C "$O" tag v0.2.0
C2="$(commit two)"; git -C "$O" tag v0.10.0
C3="$(commit three)"; git -C "$O" tag nightly; git -C "$O" tag v1.0-rc1
run latest DIR="$T/clone" LOOP_LINUX_BUILD_REPO="$O" -- bash "$ROOT/get.sh"
check "the latest release tag by version (v0.10.0 after v0.2.0; other tags ignored), not main" eval '[ "$rc" = 0 ] &&
  has "$T/latest.out" "Using the latest release of these scripts, v0.10.0" && has "$T/latest.out" "RAN $C2" && has "$T/latest.out" "commit $C2"'
run ref-main DIR="$T/clone" LOOP_LINUX_BUILD_REPO="$O" LOOP_LINUX_BUILD_REF=main -- bash "$ROOT/get.sh"
check "LOOP_LINUX_BUILD_REF=main: the newest commit of main" eval '[ "$rc" = 0 ] && has "$T/ref-main.out" "RAN $C3"'
run ref-commit DIR="$T/clone" LOOP_LINUX_BUILD_REPO="$O" LOOP_LINUX_BUILD_REF="$C1" -- bash "$ROOT/get.sh"
check "LOOP_LINUX_BUILD_REF=<commit>" eval '[ "$rc" = 0 ] && has "$T/ref-commit.out" "RAN $C1"'
C4="$(commit four)"; git -C "$O" tag v0.11.0; commit five >/dev/null
run update DIR="$T/clone" LOOP_LINUX_BUILD_REPO="$O" -- bash "$ROOT/get.sh"
check "an existing clone is updated to a newer release" eval '[ "$rc" = 0 ] && has "$T/update.out" "v0.11.0" && has "$T/update.out" "RAN $C4"'
run badref DIR="$T/clone" LOOP_LINUX_BUILD_REPO="$O" LOOP_LINUX_BUILD_REF=no-such-ref -- bash "$ROOT/get.sh"
check "an unknown LOOP_LINUX_BUILD_REF stops" eval '[ "$rc" != 0 ] && has "$T/badref.out" "LOOP_LINUX_BUILD_REF=no-such-ref is not a tag, branch or commit"'
echo changed >"$T/clone/version.txt"
run changed DIR="$T/clone" LOOP_LINUX_BUILD_REPO="$O" -- bash "$ROOT/get.sh"
check "changed files in the clone: stops, changes nothing" eval '[ "$rc" != 0 ] && has "$T/changed.out" "files were changed there" && [ "$(cat "$T/clone/version.txt")" = changed ]'

echo "== .github/scripts/loop-image.sh tag"
run tag1 -- "$T/proj/.github/scripts/loop-image.sh" tag
TAG1="$(cat "$T/tag1.out")"
run tag2 -- "$T/proj/.github/scripts/loop-image.sh" tag
check "the tag is 16 hex digits and the same for the same files" eval '[[ "$TAG1" =~ ^[0-9a-f]{16}$ ]] && [ "$(cat "$T/tag2.out")" = "$TAG1" ]'
run tag-root -- "$ROOT/.github/scripts/loop-image.sh" tag
check "the same in another copy of the same files" [ "$(cat "$T/tag-root.out")" = "$TAG1" ]
echo "# docs only" >>"$T/proj/README.md"
run tag3 -- "$T/proj/.github/scripts/loop-image.sh" tag
check "a change to the docs does not change it" [ "$(cat "$T/tag3.out")" = "$TAG1" ]
echo "# changed" >>"$T/proj/build-loop.sh"
run tag4 -- "$T/proj/.github/scripts/loop-image.sh" tag
check "a change to a script the image copies does" [ "$(cat "$T/tag4.out")" != "$TAG1" ]
echo "# changed" >>"$T/proj/tools/plutil"
run tag5 -- "$T/proj/.github/scripts/loop-image.sh" tag
check "so does a change in tools/" [ "$(cat "$T/tag5.out")" != "$(cat "$T/tag4.out")" ]
check "the Dockerfile copies exactly what the tag covers (*.sh and tools)" eval '[ "$(grep -c "^COPY" "$ROOT/Dockerfile")" = 2 ] &&
  grep -qF "COPY --chown=builder *.sh " "$ROOT/Dockerfile" && grep -qF "COPY --chown=builder tools " "$ROOT/Dockerfile"'

echo "== The workflows"
# step WORKFLOW "STEP NAME": the run: script of that step, as a file
step_script() {
  python3 -I - "$ROOT/.github/workflows/$1" "$2" >"$T/step.sh" <<'EOF'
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
for wf in build-loop.yml get-xcode.yml; do
  check "$wf: no pull_request trigger" eval '! grep -qE "^ *(pull_request|pull_request_target):" "$ROOT/.github/workflows/$wf"'
  if [ "$wf" = get-xcode.yml ]; then
    # Get Xcode pushes no image (it runs on the runner directly), so no job may write packages.
    check "$wf: no packages: write (it pushes no image)" eval '! grep -qE "^ +packages: write" "$ROOT/.github/workflows/$wf"'
  else
    check "$wf: packages: write in one job only (the one that pushes the image)" eval '[ "$(grep -cE "^ +packages: write" "$ROOT/.github/workflows/$wf")" = 1 ] && grep -qF "permissions: {}" "$ROOT/.github/workflows/$wf"'
  fi
  check "$wf: Xcode.xip cached under the exact key, no fallback keys" eval 'grep -qF "key: xcode-xip-\${{ env.XCODE_VERSION }}" "$ROOT/.github/workflows/$wf" && ! grep -q "restore-keys" "$ROOT/.github/workflows/$wf"'
done
check "names: 1 · Get Xcode (one time), 2 · Build Loop" eval 'head -1 "$ROOT/.github/workflows/get-xcode.yml" | grep -qxF "name: 1 · Get Xcode (one time)" && head -1 "$ROOT/.github/workflows/build-loop.yml" | grep -qxF "name: 2 · Build Loop"'
check "Build Loop runs every 3 days" grep -qF "cron: '17 5 */3 * *'" "$ROOT/.github/workflows/build-loop.yml"
check "every step of both workflows has a timeout" eval '[ "$(grep -cE "^      - (name|uses):" "$ROOT"/.github/workflows/*.yml | awk -F: "{s+=\$2} END {print s}")" = "$(grep -cE "^        timeout-minutes:" "$ROOT"/.github/workflows/*.yml | awk -F: "{s+=\$2} END {print s}")" ]'

# The first step of Build Loop: is Xcode in the cache, Xcode.app (macOS runner) or Xcode.xip (gh stand-in). The step
# runs in the checkout (it calls .github/scripts/xcode-app.sh for the key).
step_script build-loop.yml "Is Xcode in the cache?" && cp "$T/step.sh" "$T/cachecheck.sh.in"
{ echo "cd '$ROOT'"; cat "$T/cachecheck.sh.in"; } >"$T/cachecheck.sh"
cat >"$T/bin/gh" <<'EOF'
#!/bin/sh
case "$*" in
  *"--jq .default_branch"*) echo main ;;
  *actions/caches*) [ "${STUB_GH_FAIL:-0}" = 1 ] && exit 1; printf '%s\n' "$STUB_CACHES" ;;
esac
EOF
chmod 755 "$T/bin/gh"
CC=(XCODE_VERSION=27.0 GITHUB_REF=refs/heads/main REPO=someone/loop-linux-build GH_TOKEN=x XCODE_XIP_URL= GITHUB_OUTPUT="$T/cc-out")
run cache-hit "${CC[@]}" STUB_CACHES="xcode-xip-27.0 refs/heads/main" -- bash -e "$T/cachecheck.sh"
check "cache entry there: passes" eval '[ "$rc" = 0 ] && has "$T/cache-hit.out" "is in the cache (key xcode-xip-27.0"'
check "the Xcode.app key goes to the build job" grep -qxF "app_key=xcode-app-27.0-27A266a" "$T/cc-out"
run cache-app "${CC[@]}" STUB_CACHES="xcode-app-27.0-27A266a refs/heads/main" -- bash -e "$T/cachecheck.sh"
check "Xcode.app entry (macOS runner) there: passes" eval '[ "$rc" = 0 ] && has "$T/cache-app.out" "is in the cache (key xcode-app-27.0-27A266a"'
run cache-appbuild "${CC[@]}" STUB_CACHES="xcode-app-27.0-27A999 refs/heads/main" -- bash -e "$T/cachecheck.sh"
check "Xcode.app entry of another build: not used" eval '[ "$rc" = 1 ]'
: >"$T/cc-out"
run cache-unknown "${CC[@]}" XCODE_VERSION=26.4 STUB_CACHES="xcode-xip-26.4 refs/heads/main" -- bash -e "$T/cachecheck.sh"
check "version not in the table of builds: Xcode.xip still works, no Xcode.app key" eval '[ "$rc" = 0 ] && grep -qxF "app_key=" "$T/cc-out"'
run cache-miss "${CC[@]}" STUB_CACHES="xcode-xip-27.0.1 refs/heads/main
xcode-xip-27.0 refs/heads/other-branch" -- bash -e "$T/cachecheck.sh"
check "no entry with the exact key on this or the default branch: stops at once, says to run 1 · Get Xcode again" eval '[ "$rc" = 1 ] &&
  has "$T/cache-miss.out" "::error::No Xcode: the cache has no entry xcode-app-27.0-27A266a or xcode-xip-27.0" && has "$T/cache-miss.out" "Run the workflow \"1 · Get Xcode (one time)\" again"'
check "no entry: names both sources" eval 'has "$T/cache-miss.out" "source github-macos-runner (the default, no Apple ID needed) or apple-id"'
run cache-url "${CC[@]}" STUB_CACHES="" XCODE_XIP_URL=https://example.invalid/x -- bash -e "$T/cachecheck.sh"
check "no entry, but XCODE_XIP_URL: goes on" eval '[ "$rc" = 0 ] && has "$T/cache-url.out" "XCODE_XIP_URL"'
run cache-api "${CC[@]}" STUB_GH_FAIL=1 -- bash -e "$T/cachecheck.sh"
check "cache list unavailable: a warning, the build job checks after restoring" eval '[ "$rc" = 0 ] && has "$T/cache-api.out" "::warning::Could not list"'

# Build Loop's build job: Xcode.app from the cache (SHA-256 checked, unpacked, XCODE_SRC set), or the clear stop
step_script build-loop.yml "Check where Xcode comes from" && { echo "cd '$ROOT'"; cat "$T/step.sh"; } >"$T/where.sh"
mkdir -p "$T/fakeapp/Xcode_27.app/Contents" "$T/home/xcode-app" "$T/rt"
printf '<plist><dict><key>ProductBuildVersion</key><string>27A266a</string></dict></plist>\n' >"$T/fakeapp/Xcode_27.app/Contents/version.plist"
"$ROOT/.github/scripts/xcode-app.sh" pack "$T/fakeapp/Xcode_27.app" "$T/home/xcode-app" 27.0 27A266a >/dev/null 2>&1
W=(XCODE_VERSION=27.0 APP_KEY=xcode-app-27.0-27A266a RUNNER_TEMP="$T/rt" GITHUB_ENV="$T/where-env" XCODE_XIP_URL=)
run where-app "${W[@]}" APP_HIT=true -- bash -e "$T/where.sh"
check "build job: Xcode.app unpacked, XCODE_SRC points to it, the archive removed" eval '[ "$rc" = 0 ] &&
  grep -qxF "XCODE_SRC=$T/rt/xcode-app/Xcode_27.app" "$T/where-env" && [ -f "$T/rt/xcode-app/Xcode_27.app/Contents/version.plist" ] && [ ! -e "$T/home/xcode-app" ]'
run where-none "${W[@]}" APP_HIT= CACHE_HIT= -- bash -e "$T/where.sh"
check "build job: no Xcode anywhere: stops, names both cache keys and both sources" eval '[ "$rc" = 1 ] &&
  has "$T/where-none.out" "no entry xcode-app-27.0-27A266a or xcode-xip-27.0" && has "$T/where-none.out" "github-macos-runner (the default, no Apple ID needed) or apple-id"'

# The summary of Build Loop
step_script build-loop.yml "Summary" && cp "$T/step.sh" "$T/summary.sh"
mkdir -p "$T/sum/out" && cp "$ROOT/safety.sh" "$T/sum/" && echo "b5bcc62 Update submodules to dev (#626)" >"$T/sum/out/revision.txt"
echo "passed (LoopTests LoopKitTests) in 60 s" >"$T/sum/out/loop-tests.txt"
SUM=(GITHUB_STEP_SUMMARY="$T/sum/summary.md" LOOP_WORKSPACE="https://someone:secret-token@github.com/LoopKit/LoopWorkspace.git"
  LOOP_BRANCH=dev XCODE_VERSION=27.0 XCODE_FROM_WHERE=cache LOOP_IMAGE="$IMG" IMAGE_BUILT=false START=0)
run summary "${SUM[@]}" OUTCOME=success BUILD_TARGET=simulator ARTIFACT=loop-linux-build-simulator-1-1 -- bash -ec "cd '$T/sum' && bash -e '$T/summary.sh'"
s="$T/sum/summary.md"
check "summary: workspace (no credentials), branch, commit, Xcode, image, artifact, duration, tests" eval 'has "$s" "| LoopWorkspace | \`https://github.com/LoopKit/LoopWorkspace.git\` |" &&
  hasnt "$s" "secret-token" && has "$s" "| Branch | \`dev\` |" && has "$s" "b5bcc62 Update submodules" && has "$s" "| Xcode | 27.0 (from cache) |" &&
  has "$s" "$IMG" && has "$s" "loop-linux-build-simulator-1-1" && has "$s" "| Duration |" && has "$s" "passed (LoopTests LoopKitTests)"'
check "summary: the safety note" eval 'has "$s" "> [!WARNING]" && has "$s" "> Test it before you rely on it. This is not medical advice"'
rm -f "$s"
run summary-dev "${SUM[@]}" OUTCOME=failure BUILD_TARGET=device PRIVATE_REPO=false ARTIFACT=loop-linux-build-device-ipa-1-1-PUBLIC-anyone-can-download -- bash -ec "cd '$T/sum' && bash -e '$T/summary.sh'"
check "summary, device build in a public repository: failed, and anyone can download the .ipa" eval 'has "$s" "device build: FAILED" &&
  has "$s" "This repository is public: anyone can download this run" && has "$s" "PUBLIC-anyone-can-download"'
step_script build-loop.yml "Start" && cp "$T/step.sh" "$T/start.sh"
run name-pub BUILD_TARGET=device PRIVATE_REPO=false KEEP_IPA=true RUN=7-1 GITHUB_ENV="$T/env-pub" -- bash -e "$T/start.sh"
run name-priv BUILD_TARGET=device PRIVATE_REPO=true KEEP_IPA=true RUN=7-1 GITHUB_ENV="$T/env-priv" -- bash -e "$T/start.sh"
run name-sim BUILD_TARGET=simulator RUN=7-1 GITHUB_ENV="$T/env-sim" -- bash -e "$T/start.sh"
check "artifact names: a public repository's device build has only logs (no .ipa) and says that anyone can download it" eval 'grep -qxF "ARTIFACT=loop-linux-build-device-logs-7-1-PUBLIC-anyone-can-download" "$T/env-pub" &&
  grep -qxF "ARTIFACT=loop-linux-build-device-ipa-7-1" "$T/env-priv" && grep -qxF "ARTIFACT=loop-linux-build-simulator-7-1" "$T/env-sim"'

echo; echo "passed $pass, failed $failed"
[ "$failed" = 0 ]
