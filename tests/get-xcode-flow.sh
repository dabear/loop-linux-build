#!/usr/bin/env bash
# Tests get-xcode.sh's control flow, and that the build scripts stop without Xcode, with stand-ins: an AppRun that
# records its arguments and standard input (no Apple sign-in, no network), and fake docker, uname, ssh and rsync.
# Runs on Linux or a Mac:  tests/get-xcode-flow.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
pass=0 failed=0
ok()  { pass=$((pass + 1)); echo "ok   $*"; }
bad() {
  failed=$((failed + 1)); echo "FAIL $* (exit $rc)"
  sed 's/^/     | /' "$T/$last.out" | tail -n 8
}
check() { local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
has()  { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }

# The stand-in simulator tool: logs each call; download-xcode makes an empty Xcode_<version>.xip in --dir.
cat >"$T/AppRun" <<'EOF'
#!/usr/bin/env bash
log="$STUB_LOG"
echo "ARGS: $*" >>"$log"
env | grep -q '^APPLE_ID_PASSWORD=' && echo "PWENV: visible" >>"$log"
prev=""
for a in "$@"; do
  if [ "$prev" = --password-file ]; then
    echo "PWFILE: $a" >>"$log"; echo "PWMODE: $(ls -ln "$a" | cut -c1-10)" >>"$log"; echo "PW: $(cat "$a")" >>"$log"
  fi
  [ "$prev" = --dir ] && dir="$a"
  prev="$a"
done
case "$1 $2" in
  "account agree") exit 0 ;;
  "account login")
    if [ -t 0 ]; then echo "STDIN: tty" >>"$log"; else echo "STDIN: [$(cat)]" >>"$log"; fi
    exit "${STUB_LOGIN_RC:-0}" ;;
  "account download-xcode")
    [ "${STUB_DL_RC:-0}" = 0 ] || exit "$STUB_DL_RC"
    : >"$dir/Xcode_$3.xip"; echo "$dir/Xcode_$3.xip verified: signed by Apple"; exit 0 ;;
esac
exit 99
EOF
# Fake docker: info and build work; run records its arguments and the mounted password file, and makes the .xip.
cat >"$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "DOCKER: $*" >>"$STUB_LOG"
case "$1" in
  info) [ "${2:-}" = --format ] && echo /var/lib/docker; exit 0 ;;
  run)
    for a in "$@"; do
      case "$a" in
        type=bind,src=*,dst=/run/get-xcode,readonly) s="${a#type=bind,src=}"; s="${s%%,*}"
          echo "MOUNTPW: $(ls -ln "$s/password" | cut -c1-10) $(cat "$s/password")" >>"$STUB_LOG"
          [ -f "$s/code" ] && echo "MOUNTCODE: $(cat "$s/code")" >>"$STUB_LOG" ;;
        type=bind,src=*,dst=/xcode) x="${a#type=bind,src=}"; x="${x%%,*}" ;;
      esac
    done
    [ "${STUB_RUN_RC:-0}" = 0 ] || exit "$STUB_RUN_RC"
    : >"$x/Xcode_${XCODE_VERSION:-27.0}.xip"; exit 0 ;;
esac
exit 0
EOF
cat >"$T/bin/uname" <<'EOF'
#!/bin/sh
case "${1:-}" in -m) echo x86_64 ;; *) echo Linux ;; esac
EOF
cat >"$T/bin/ssh" <<'EOF'
#!/bin/sh
echo "SSH: $*" >>"$STUB_LOG"
EOF
cat >"$T/bin/rsync" <<'EOF'
#!/bin/sh
echo "RSYNC: $*" >>"$STUB_LOG"
EOF
chmod +x "$T/AppRun" "$T/bin/"*

PW="not-a-real-password"
# run NAME [VAR=value ...] -- COMMAND...: a clean environment (only PATH and a fresh HOME), output in $T/NAME.out
run() {
  local name="$1"; shift
  local vars=()
  last="$name"
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  rm -rf "${T:?}/home"; mkdir -p "$T/home"; : >"$T/log"
  env -i PATH="$PATH" HOME="$T/home" STUB_LOG="$T/log" SIM="$T/AppRun" ${vars[@]+"${vars[@]}"} "$@" \
    </dev/null >"$T/$name.out" 2>&1
  rc=$?
}
GX="$ROOT/get-xcode.sh"
BASE=(APPLE_ID=someone@example.com ACCEPT_APPLE_TERMS=1)

echo "== get-xcode.sh"
run present -- bash -c "mkdir -p \$HOME/xcode && : >\$HOME/xcode/Xcode_27.0.xip && exec '$GX'"
check "xip present: exit 0" [ "$rc" = 0 ]
check "xip present: says where" has "$T/present.out" "Xcode.xip: $T/home/xcode/Xcode_27.0.xip"
check "xip present: AppRun not called" [ ! -s "$T/log" ]

run present27 -- bash -c "mkdir -p \$HOME/xcode && : >\$HOME/xcode/Xcode_27.xip && exec '$GX'"
check "Xcode_27.xip counts as 27.0" has "$T/present27.out" "already downloaded"

run noterms APPLE_ID=someone@example.com APPLE_ID_PASSWORD="$PW" -- "$GX"
check "terms not accepted: exit non-zero" [ "$rc" != 0 ]
check "terms not accepted: explains, says how to opt in" has "$T/noterms.out" "ACCEPT_APPLE_TERMS=1"
check "terms not accepted: names Apple-branded computers" has "$T/noterms.out" "Apple-branded computers"
check "terms not accepted: AppRun not called (no silent agree)" [ ! -s "$T/log" ]

run terms0 APPLE_ID=someone@example.com APPLE_ID_PASSWORD="$PW" ACCEPT_APPLE_TERMS=yes X86SIM_ACCEPT_APPLE_TERMS=1 -- "$GX"
check "only ACCEPT_APPLE_TERMS=1 accepts (not yes, not X86SIM_...)" [ "$rc" != 0 ] && [ ! -s "$T/log" ]

run noid ACCEPT_APPLE_TERMS=1 APPLE_ID_PASSWORD="$PW" -- "$GX"
check "no APPLE_ID: exit non-zero with example" [ "$rc" != 0 ] && has "$T/noid.out" "APPLE_ID=you@example.com"

run nopw "${BASE[@]}" -- "$GX"
check "no password, no terminal: exit non-zero" [ "$rc" != 0 ]
check "no password: says what to set" has "$T/nopw.out" "APPLE_ID_PASSWORD_FILE"
check "no password: AppRun not called" [ ! -s "$T/log" ]

run badcode "${BASE[@]}" APPLE_ID_PASSWORD="$PW" APPLE_2FA_CODE="12a456" -- "$GX"
check "code with letters: refused before sign-in" [ "$rc" != 0 ] && [ ! -s "$T/log" ]

run code "${BASE[@]}" APPLE_ID_PASSWORD="$PW" APPLE_2FA_CODE="123 456" -- "$GX"
check "code given: exit 0" [ "$rc" = 0 ]
check "code given: terms accepted with agree --yes" has "$T/log" "ARGS: account agree --yes"
check "code given: login with --password-file" has "$T/log" "ARGS: account login someone@example.com --password-file "
check "code given: code fed on stdin" has "$T/log" "STDIN: [123456]"
check "code given: password file is 0600" has "$T/log" "PWMODE: -rw-------"
check "code given: password file holds the password" has "$T/log" "PW: $PW"
check "code given: download-xcode 27.0 into ~/xcode, no setup" \
  has "$T/log" "ARGS: account download-xcode 27.0 --dir $T/home/xcode --no-setup --password-file "
check "code given: password never in arguments" hasnt "$T/log" "ARGS: account login someone@example.com $PW"
check "code given: password not in AppRun's environment" hasnt "$T/log" "PWENV: visible"
check "code given: password not in the output" hasnt "$T/code.out" "$PW"
check "code given: prints where the xip is" has "$T/code.out" "Xcode.xip: $T/home/xcode/Xcode_27.0.xip"
pwfile="$(sed -n 's/^PWFILE: //p' "$T/log" | head -1)"
check "code given: password file removed afterwards" [ -n "$pwfile" ] && [ ! -e "$pwfile" ]

printf '%s\n' "$PW" >"$T/pwfile"; chmod 600 "$T/pwfile"
run pwfile "${BASE[@]}" APPLE_ID_PASSWORD_FILE="$T/pwfile" XCODE_VERSION=26.4 XCODE_DIR="$T/xc" -- "$GX"
check "password file + version + dir: exit 0" [ "$rc" = 0 ] && [ -f "$T/xc/Xcode_26.4.xip" ]
check "password file: no code, no terminal: stdin empty" has "$T/log" "STDIN: []"
check "password file: copied, original kept" [ -f "$T/pwfile" ] && hasnt "$T/log" "PWFILE: $T/pwfile"

run wrongpw "${BASE[@]}" APPLE_ID_PASSWORD="$PW" STUB_LOGIN_RC=3 -- "$GX"
check "wrong password: AppRun's exit code 3 propagates" [ "$rc" = 3 ]
check "wrong password: says the sign-in failed" has "$T/wrongpw.out" "the sign-in to Apple failed (exit 3)"
check "wrong password, no code, no terminal: explains how to get a code" has "$T/wrongpw.out" "Get Verification Code"
check "wrong password: no download tried" hasnt "$T/log" "download-xcode"

run wrongcode "${BASE[@]}" APPLE_ID_PASSWORD="$PW" APPLE_2FA_CODE=111111 STUB_LOGIN_RC=1 -- "$GX"
check "rejected code: exit 1, says to make a new one" [ "$rc" = 1 ] && has "$T/wrongcode.out" "make a new one"

run dlfail "${BASE[@]}" APPLE_ID_PASSWORD="$PW" STUB_DL_RC=4 -- "$GX"
check "download fails: exit code 4 propagates" [ "$rc" = 4 ]
check "download fails: suggests 27 for 27.0, resume" has "$T/dlfail.out" "XCODE_VERSION=27" && has "$T/dlfail.out" "resume"

run docker "${BASE[@]}" APPLE_ID_PASSWORD="$PW" APPLE_2FA_CODE=654321 PATH="$T/bin:$PATH" -- "$GX" --docker
check "--docker: exit 0, prints the host path" [ "$rc" = 0 ] && has "$T/docker.out" "Xcode.xip: $T/home/xcode/Xcode_27.0.xip"
check "--docker: password as a 0600 mounted file" has "$T/log" "MOUNTPW: -rw------- $PW"
check "--docker: code as a mounted file" has "$T/log" "MOUNTCODE: 654321"
check "--docker: no password in docker's arguments" bash -c "! grep '^DOCKER: run' '$T/log' | grep -qF -- '$PW'"
check "--docker: APPLE_ID_PASSWORD not passed as container env" bash -c "! grep '^DOCKER: run' '$T/log' | grep -qE -- '-e APPLE_ID_PASSWORD( |\$|=[^/])'"
check "--docker: ~/xcode mounted writable, the secrets read-only" \
  has "$T/log" "type=bind,src=$T/home/xcode,dst=/xcode " && has "$T/log" "dst=/run/get-xcode,readonly"
check "--docker: AppRun not run on the host" hasnt "$T/log" "ARGS:"

run dockerfail "${BASE[@]}" APPLE_ID_PASSWORD="$PW" STUB_RUN_RC=3 PATH="$T/bin:$PATH" -- "$GX" --docker
check "--docker: the container's exit code propagates" [ "$rc" = 3 ]

run dockernoterms APPLE_ID=someone@example.com APPLE_ID_PASSWORD="$PW" PATH="$T/bin:$PATH" -- "$GX" --docker
check "--docker without terms: stops before docker" [ "$rc" != 0 ] && hasnt "$T/log" "DOCKER: build"

echo "== build entry points without Xcode"
run rol PATH="$T/bin:$PATH" -- "$ROOT/run-on-linux.sh"
check "run-on-linux: exit non-zero, names get-xcode.sh" [ "$rc" != 0 ] && has "$T/rol.out" "ACCEPT_APPLE_TERMS=1 ./get-xcode.sh"
check "run-on-linux: never calls the simulator tool" [ ! -s "$T/log" ]
run bid PATH="$T/bin:$PATH" -- "$ROOT/build-in-docker.sh"
check "build-in-docker: exit non-zero, names get-xcode.sh --docker" [ "$rc" != 0 ] && has "$T/bid.out" "./get-xcode.sh --docker"
check "build-in-docker: stops before the image build" hasnt "$T/log" "DOCKER: build"
run found PATH="$T/bin:$PATH" -- bash -c ". '$ROOT/find-xcode.sh'; mkdir -p \$HOME/xcode; : >\$HOME/xcode/Xcode_27.0.xip; find_xcode"
check "find-xcode: finds ~/xcode/Xcode*.xip" has "$T/found.out" "$T/home/xcode/Xcode_27.0.xip"
if ! compgen -G "/Applications/Xcode*.app" >/dev/null; then
  run bos PATH="$T/bin:$PATH" -- "$ROOT/build-on-server.sh" user@server.example
  check "build-on-server: no Xcode anywhere: names get-xcode.sh --docker" [ "$rc" != 0 ] && has "$T/bos.out" "./get-xcode.sh --docker"
  check "build-on-server: no build started" hasnt "$T/log" "build-in-docker.sh"
else
  echo "skip build-on-server (this Mac has Xcode in /Applications)"
fi

echo; echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
