#!/usr/bin/env bash
# On a Linux computer with Docker: build Loop in a container, results in ./out. Nothing is installed on the host and
# no sudo is needed (your user must be able to run docker). Needs no terminal, so it also runs in CI.
#
#   XCODE_SRC / XCODE_FROM  where the iOS SDK comes from; see find-xcode.sh (searched automatically; none found: it
#               stops before any download and names the one-off ./get-xcode.sh, it never signs in to Apple)
#   LOOP_BRANCH    LoopWorkspace branch or tag (default dev)
#   BUILD_ONLY  1 (default): build only, the app lands in out/Loop.app.tar.gz; 0: also run it in the simulator
#               in the container
#   LOOP_IMAGE  a prebuilt image of this project's Dockerfile and scripts to use instead of building one (GitHub
#               Actions pulls it from GitHub Container Registry); pulled if it is not here yet. Unset (the default):
#               the image loop-linux-build is built here, as always
#   LOOP_VOLUME the Docker volume that keeps the container's home folder (downloads, toolchain) between runs (default
#               loop-linux-home). none: no volume, the home folder stays in the container, so the next run starts from
#               the image again (GitHub Actions: every run starts clean anyway, and the tools image's tools are then
#               used in place instead of being copied into a new volume)
#   LOOP_WORKSPACE, LOOP_COMMIT, SCHEME, BUILD_SETTINGS, RUNTIME_BUILD, SIM_VER, SIM_SHA256, SWIFT_VER, PHONE, MODEL,
#   LOOP_TESTS, SKIP_LOOP_TESTS, LOOP_TEST_TARGETS, CI_RUN_URL, LOOP_LINUX_MIRROR: passed to the container when set
#   (README, Settings)
#   BUILD_TARGET=device  a signed out/Loop.ipa for real iPhones; needs DEVICE_BUILD_ACK=1, SIGNING_DIR and TEAM_ID
#               (README, "Signed builds for a real iPhone"). SIGNING_DIR is mounted read-only; no secret is a
#               container variable.
# Exits non-zero when the build fails or produces no app.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUTDIR="$HERE/out"
NAME=loop-linux-build      # image (when built here) and container
VOLUME="${LOOP_VOLUME:-loop-linux-home}"   # downloads and toolchain, kept between runs (none: not kept)
IMAGE="${LOOP_IMAGE:-$NAME}"
VOLUME_ARGS=(-v "$VOLUME:/home/builder")
[ "$VOLUME" != none ] || VOLUME_ARGS=()
die() { echo "error: $*" >&2; exit 1; }
step() { printf '\n== %s\n' "$*"; }
. "$HERE/safety.sh"

BUILD_TARGET="${BUILD_TARGET:-simulator}"
RESULT=Loop.app.tar.gz
DEVICE_ARGS=()
case "$BUILD_TARGET" in
  simulator) safety_notice ;;
  device)
    # Before anything is downloaded: the opt-in, the warning, the signing inputs (checked again in the container)
    . "$HERE/device-build.sh"
    device_check_ack || exit 1
    device_warning start
    device_check_inputs "$HERE" || exit 1
    SIGNING_SRC="$(cd "$SIGNING_DIR" && pwd -P)"
    RESULT=Loop.ipa
    BUILD_ONLY=1   # no simulator in a device build
    DEVICE_ARGS=(--mount "type=bind,src=$SIGNING_SRC,dst=/run/signing,readonly" -e SIGNING_DIR=/run/signing
                 -e BUILD_TARGET -e DEVICE_BUILD_ACK -e TEAM_ID -e MAIN_APP_BUNDLE_IDENTIFIER)
    export BUILD_TARGET DEVICE_BUILD_ACK TEAM_ID MAIN_APP_BUNDLE_IDENTIFIER ;;
  *) die "BUILD_TARGET must be simulator or device (got \"$BUILD_TARGET\")" ;;
esac

# Preflight: Docker usable, CPU, disk. Before anything big is downloaded.
command -v docker >/dev/null || die "Docker is not installed. Install it (https://docs.docker.com/engine/install/),
  or build without Docker: NATIVE=1 (README, Option C)."
if ! err="$(docker info 2>&1 >/dev/null)"; then
  case "$err" in
    *"permission denied"*) die "your user may not use Docker. Run: sudo usermod -aG docker \$USER
  then log out and in again (or restart), and run this again." ;;
    *) die "Docker is not running or not reachable: ${err%%$'\n'*}
  Start it, for example: sudo systemctl start docker" ;;
  esac
fi
. "$HERE/find-xcode.sh"
need_gb=60
[ "${LOOP_TESTS:-0}" = 1 ] && [ "${SKIP_LOOP_TESTS:-0}" != 1 ] && need_gb=95   # + the iOS runtime for the tests
preflight "$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || echo /var/lib/docker)" "$need_gb"
resolve_xcode || die "$(no_xcode_help)"   # before the image build and the downloads; never signs in to Apple
XCODE_NAME="$(basename "$XCODE_SRC")"

if [ -n "${LOOP_IMAGE:-}" ]; then
  step "Docker image: $LOOP_IMAGE (prebuilt, so no docker build here)"
  if ! docker image inspect "$LOOP_IMAGE" >/dev/null 2>&1; then
    for i in 1 2 3; do
      docker pull -q "$LOOP_IMAGE" >/dev/null && break
      [ "$i" = 3 ] && die "could not pull $LOOP_IMAGE (3 tries). Unset LOOP_IMAGE to build the image here instead."
      echo "   pull failed; trying again in $((i * 20)) s"; sleep $((i * 20))
    done
  fi
else
  # The project folder is the image's build context: no signing files may be in it
  check_no_signing_files "$HERE" || exit 1
  step "Docker image (the first time: about 15 minutes; later runs reuse it)"
  # --network host: Docker's bridge network can be far slower than the host's (seen behind a VPN).
  docker build -q --network host -t "$NAME" "$HERE" >/dev/null
fi

if [ "$VOLUME" = none ]; then
  step "Setup and build in the container (no volume: LOOP_VOLUME=none, so nothing is kept for the next run)"
else
  step "Setup and build in the container (the first run can take 30 minutes or more; later runs reuse the volume $VOLUME)"
fi
echo "   Only progress lines are shown here; the full log is saved to out/container.log at the end."
docker rm -f "$NAME" >/dev/null 2>&1 || true   # a container left over from an earlier run
# Results from an earlier run must not pass for this run's.
rm -f "$OUTDIR"/{Loop.app.tar.gz,Loop.ipa,signing-summary.md,build.log,container.log,revision.txt,app.log,loop-running.png,SAFETY-NOTICE.txt,loop-tests.txt,test.log}
# --privileged: the simulator tool uses user namespaces. It gives the container full access to this computer, so only
# this project's scripts run in it. Only Xcode itself is mounted, read-only (and for a device build SIGNING_DIR,
# read-only, at /run/signing: the certificate and its password are files there, never container variables).
# LOOP_REPO: the old name of LOOP_WORKSPACE, still accepted.
export LOOP_WORKSPACE="${LOOP_WORKSPACE:-${LOOP_REPO:-}}"
CI_RUN_URL="$(ci_run_url)"; export CI_RUN_URL   # the build details in the app: the container has no GITHUB_* variables
# --ulimit: containers start with a soft limit of 1024 open files, which the compiler's module cache exceeds
# ("Too many open files").
docker run -d --name "$NAME" --privileged --network host --ulimit nofile=524288:524288 \
  ${VOLUME_ARGS[@]+"${VOLUME_ARGS[@]}"} \
  --mount "type=bind,src=$XCODE_SRC,dst=/xcode/$XCODE_NAME,readonly" \
  -e XCODE_SRC="/xcode/$XCODE_NAME" -e LOOP_BRANCH="${LOOP_BRANCH:-${LOOP_REF:-dev}}" -e BUILD_ONLY="${BUILD_ONLY:-1}" \
  -e LOOP_WORKSPACE -e LOOP_COMMIT -e SCHEME -e BUILD_SETTINGS -e RUNTIME_BUILD -e SIM_VER -e SIM_SHA256 -e SWIFT_VER -e PHONE -e MODEL \
  -e LOOP_TESTS -e SKIP_LOOP_TESTS -e LOOP_TEST_TARGETS -e CI_RUN_URL -e LOOP_LINUX_MIRROR -e SAFETY_NOTICE_SHOWN=1 \
  ${DEVICE_ARGS[@]+"${DEVICE_ARGS[@]}"} "$IMAGE" >/dev/null
# The logs, also when this script is stopped before the end
save_logs() {
  mkdir -p "$OUTDIR"
  docker logs "$NAME" >"$OUTDIR/container.log" 2>&1 || true
  docker cp "$NAME:/home/builder/loop-build-out/." "$OUTDIR/" 2>/dev/null || true
}
# Stop the container too when this script is interrupted (Ctrl-C, or a cancelled or timed-out CI job); keep its logs.
trap 'echo; echo "stopping the build container (its log goes to out/container.log)"; docker stop -t 5 "$NAME" >/dev/null 2>&1; save_logs; exit 130' INT TERM
# The filter only decides what is shown; the build's result comes from `docker wait` below.
docker logs -f "$NAME" 2>&1 | grep --line-buffered -E '^== |^!! |^  fix:|BUILD (SUCCEEDED|FAILED)|built in|error:|FAIL|No space left|Loop.s (unit )?tests' || true
status="$(docker wait "$NAME")"
trap - INT TERM

step "Results in $OUTDIR"
save_logs
ls -lh "$OUTDIR"
if [ "$status" != 0 ]; then
  echo; echo "Last lines of the log:"; tail -n 25 "$OUTDIR/container.log" || true
  echo "error: the build stopped (exit $status). Full log: $OUTDIR/container.log (and build.log if the build started)" >&2
  exit "$status"
fi
[ -s "$OUTDIR/$RESULT" ] || die "the container finished but $OUTDIR/$RESULT is missing; see $OUTDIR/container.log"
echo "Done: $OUTDIR/$RESULT"
if [ "$BUILD_TARGET" = device ]; then
  device_warning end
else
  echo "Run it in Apple's Simulator on a Mac: copy it there and run ./run-in-apple-simulator.sh Loop.app.tar.gz"
  safety_notice
fi
