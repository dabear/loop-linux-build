#!/usr/bin/env bash
# GitHub Actions: this project's Docker image in GitHub Container Registry (ghcr.io/<owner>/loop-linux-build), tagged
# with a hash of the Dockerfile and the files it copies (*.sh, tools/). Building it from Ubuntu's pinned package
# snapshot takes about 13 minutes, so it is built once per change of those files and pulled by later runs.
#
#   loop-image.sh tag      prints the tag (16 hex digits; the same files give the same tag)
#   loop-image.sh ensure   pushes the image unless that tag is in the registry already (the only use that needs the
#                          packages: write permission); writes image=... and built=true|false to $GITHUB_OUTPUT
#   loop-image.sh pull IMAGE   pulls it (packages: read)
# Needs GH_TOKEN (the job's GITHUB_TOKEN) for ensure and pull; it goes to docker login on standard input only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# The files the Dockerfile copies (keep in step with its COPY lines), with their names, in a fixed order
image_tag() {
  (cd "$ROOT" && find Dockerfile ./*.sh tools -type f -print | LC_ALL=C sort | while IFS= read -r f; do sha256 "$f"; done \
    | sha256 | cut -c1-16)
}

image_name() {
  local owner="${GITHUB_REPOSITORY_OWNER:?not on GitHub Actions: GITHUB_REPOSITORY_OWNER is not set}"
  # Registry names are lower case; GitHub owners need not be
  echo "ghcr.io/$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')/loop-linux-build:$(image_tag)"
}

# retry N COMMAND...: up to N tries, 20 s, 40 s, ... apart
retry() {
  local n="$1" i=1; shift
  until "$@"; do
    [ "$i" -ge "$n" ] && return 1
    echo "   failed (try $i of $n); trying again in $((i * 20)) s"; sleep $((i * 20)); i=$((i + 1))
  done
}

login_once() {   # printf is a shell builtin: the token is never a process argument
  printf '%s' "$GH_TOKEN" | docker login ghcr.io -u "${GITHUB_ACTOR:-github-actions}" --password-stdin >/dev/null
}
login() {
  : "${GH_TOKEN:?set GH_TOKEN to the job token}"
  retry 3 login_once
}

case "${1:-}" in
  tag) image_tag ;;
  ensure)
    image="$(image_name)"
    login
    if docker manifest inspect "$image" >/dev/null 2>&1; then
      echo "Image $image is in the registry already: not built again."
      built=false
    else
      echo "Image $image is not in the registry yet: building it (about 13 minutes), then pushing it."
      docker build --network host \
        --label "org.opencontainers.image.source=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}" \
        --label "org.opencontainers.image.description=loop-linux-build: Ubuntu with the packages the Loop build needs, and this project's scripts. No Apple software, no secrets." \
        -t "$image" "$ROOT"
      retry 3 docker push -q "$image"
      built=true
    fi
    { echo "image=$image"; echo "built=$built"; } >>"${GITHUB_OUTPUT:-/dev/stdout}" ;;
  pull)
    image="${2:?usage: $0 pull IMAGE}"
    login
    retry 3 docker pull -q "$image" >/dev/null
    echo "Pulled $image" ;;
  *) echo "usage: $0 tag | ensure | pull IMAGE" >&2; exit 64 ;;
esac
