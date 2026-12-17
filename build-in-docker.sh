#!/usr/bin/env bash
# On a Linux computer with Docker: build Loop in a container, results in ./out. Nothing is installed on the host and
# no sudo is needed (your user must be able to run docker). Needs no terminal, so it also runs in CI.
#
#   XCODE_SRC / XCODE_FROM  where the iOS SDK comes from; see find-xcode.sh (searched automatically; none found: it
#               stops before any download and names the one-off ./get-xcode.sh, it never signs in to Apple)
#   LOOP_BRANCH    LoopWorkspace branch or tag (default dev)
#   BUILD_ONLY  1 (default): build only, the app lands in out/Loop.app.tar.gz; 0: also run it in the simulator
#               in the container
#   LOOP_WORKSPACE, SCHEME, BUILD_SETTINGS, RUNTIME_BUILD, SIM_VER, SIM_SHA256, SWIFT_VER, PHONE, MODEL: passed to the
#               container when set (see README, Settings you can change)
# Exits non-zero when the build fails or produces no app.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUTDIR="$HERE/out"
NAME=loop-linux-build      # image and container
VOLUME=loop-linux-home     # downloads and toolchain, kept between runs
die() { echo "error: $*" >&2; exit 1; }
step() { printf '\n== %s\n' "$*"; }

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
preflight "$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || echo /var/lib/docker)" 60
resolve_xcode || die "$(no_xcode_help)"   # before the image build and the downloads; never signs in to Apple
XCODE_NAME="$(basename "$XCODE_SRC")"

step "Docker image (the first time: a few minutes)"
# --network host: Docker's bridge network can be far slower than the host's (seen behind a VPN).
docker build -q --network host -t "$NAME" "$HERE" >/dev/null

step "Setup and build in the container (the first run can take 30 minutes or more; later runs reuse the volume $VOLUME)"
echo "   Only progress lines are shown here; the full log is saved to out/container.log at the end."
docker rm -f "$NAME" >/dev/null 2>&1 || true   # a container left over from an earlier run
# Results from an earlier run must not pass for this run's.
rm -f "$OUTDIR"/{Loop.app.tar.gz,build.log,container.log,revision.txt,app.log,loop-running.png}
# --privileged: the simulator tool uses user namespaces. It gives the container full access to this computer, so only
# this project's scripts run in it. Only Xcode itself is mounted, read-only.
# LOOP_REPO: the old name of LOOP_WORKSPACE, still accepted.
export LOOP_WORKSPACE="${LOOP_WORKSPACE:-${LOOP_REPO:-}}"
# --ulimit: containers start with a soft limit of 1024 open files, which the compiler's module cache exceeds
# ("Too many open files").
docker run -d --name "$NAME" --privileged --network host --ulimit nofile=524288:524288 \
  -v "$VOLUME:/home/builder" \
  --mount "type=bind,src=$XCODE_SRC,dst=/xcode/$XCODE_NAME,readonly" \
  -e XCODE_SRC="/xcode/$XCODE_NAME" -e LOOP_BRANCH="${LOOP_BRANCH:-${LOOP_REF:-dev}}" -e BUILD_ONLY="${BUILD_ONLY:-1}" \
  -e LOOP_WORKSPACE -e LOOP_COMMIT -e SCHEME -e BUILD_SETTINGS -e RUNTIME_BUILD -e SIM_VER -e SIM_SHA256 -e SWIFT_VER -e PHONE -e MODEL \
  "$NAME" >/dev/null
# Stop the container too when this script is interrupted (Ctrl-C, or a cancelled CI job).
trap 'echo; echo "stopping the build container"; docker stop -t 5 "$NAME" >/dev/null 2>&1; exit 130' INT TERM
# The filter only decides what is shown; the build's result comes from `docker wait` below.
docker logs -f "$NAME" 2>&1 | grep --line-buffered -E '^== |^!! |^  fix:|BUILD (SUCCEEDED|FAILED)|built in|error:|FAIL|No space left' || true
status="$(docker wait "$NAME")"
trap - INT TERM

step "Results in $OUTDIR"
mkdir -p "$OUTDIR"
docker logs "$NAME" >"$OUTDIR/container.log" 2>&1 || true
docker cp "$NAME:/home/builder/loop-build-out/." "$OUTDIR/" 2>/dev/null || true
ls -lh "$OUTDIR"
if [ "$status" != 0 ]; then
  echo; echo "Last lines of the log:"; tail -n 25 "$OUTDIR/container.log" || true
  echo "error: the build stopped (exit $status). Full log: $OUTDIR/container.log (and build.log if the build started)" >&2
  exit "$status"
fi
[ -s "$OUTDIR/Loop.app.tar.gz" ] || die "the container finished but $OUTDIR/Loop.app.tar.gz is missing; see $OUTDIR/container.log"
echo "Done: $OUTDIR/Loop.app.tar.gz"
echo "Run it in Apple's Simulator on a Mac: copy it there and run ./run-in-apple-simulator.sh Loop.app.tar.gz"
