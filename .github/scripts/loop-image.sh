#!/usr/bin/env bash
# GitHub Actions: this project's Docker images in GitHub Container Registry, both in the package
# ghcr.io/<owner>/loop-linux-build:
#   <tag>        the base image (Dockerfile): Ubuntu's packages and this project's scripts, tagged with a hash of the
#                Dockerfile and the files it copies (*.sh, tools/). About 13 minutes to build, from Ubuntu's pinned
#                package snapshot.
#   tools-<tag>  the tools image (Dockerfile.tools): the base image plus what setup-linux.sh installs without Xcode
#                (prepare-tools.sh: Swift, the simulator tool, xtool and x86Sim's other dev tools), tagged with a hash of
#                the base image's tag and Dockerfile.tools. About 25 minutes to build; saves each build about 20 minutes.
# Each is built once per change of its inputs and pulled by later runs. Before an image is pushed,
# no-apple-software.sh checks every path in it: Apple software stops the job, and nothing is pushed.
#
#   loop-image.sh tag         prints the base image's tag (16 hex digits; the same files give the same tag)
#   loop-image.sh tools-tag   prints the tools image's tag (tools-<16 hex digits>)
#   loop-image.sh ensure      pushes each image unless its tag is in the registry already (the only use that needs the
#                             packages: write permission); writes image=, built=, tools_image= and tools_built= to
#                             $GITHUB_OUTPUT. If the tools image does not build, a warning, and tools_image is empty:
#                             the run uses the base image (its setup then takes longer). LOOP_TOOLS_IMAGE=off: the tools
#                             image is neither built nor used.
#   loop-image.sh pull IMAGE  pulls it (packages: read)
# Needs GH_TOKEN (the job's GITHUB_TOKEN) for ensure and pull; it goes to docker login on standard input only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CHECK="$ROOT/.github/scripts/no-apple-software.sh"

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# The files the Dockerfile copies (keep in step with its COPY lines), with their names, in a fixed order
image_tag() {
  (cd "$ROOT" && find Dockerfile ./*.sh tools -type f -print | LC_ALL=C sort | while IFS= read -r f; do sha256 "$f"; done \
    | sha256 | cut -c1-16)
}

# The tools image's inputs: the base image (by its tag) and Dockerfile.tools (which copies nothing)
tools_tag() {
  echo "tools-$( { image_tag; sha256 <"$ROOT/Dockerfile.tools"; } | sha256 | cut -c1-16)"
}

repository() {
  local owner="${GITHUB_REPOSITORY_OWNER:?not on GitHub Actions: GITHUB_REPOSITORY_OWNER is not set}"
  # Registry names are lower case; GitHub owners need not be
  echo "ghcr.io/$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')/loop-linux-build"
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

# in_registry IMAGE
in_registry() { docker manifest inspect "$1" >/dev/null 2>&1; }

# is_public IMAGE: can it be pulled without logging in? (GitHub Container Registry's anonymous token)
is_public() {
  local path="${1#ghcr.io/}" token
  token="$(curl -fsS "https://ghcr.io/token?scope=repository:${path%:*}:pull" | sed -nE 's/.*"token" *: *"([^"]+)".*/\1/p')" &&
    [ -n "$token" ] &&
    curl -fsS -o /dev/null -H "Authorization: Bearer $token" \
      -H "Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.docker.distribution.manifest.list.v2+json" \
      "https://ghcr.io/v2/${path%:*}/manifests/${path##*:}"
}

# The tools image needs about 10 GB more than a standard runner has free (only on GitHub Actions' runners)
free_disk() {
  [ "${GITHUB_ACTIONS:-}" = true ] || return 0
  echo "Freeing disk space for the tools image (removing Android SDK, .NET, GHC, CodeQL)"
  sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc /usr/local/.ghcup /opt/hostedtoolcache/CodeQL || true
  df -h / || true
}

SOURCE_LABEL="org.opencontainers.image.source=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}"

case "${1:-}" in
  tag) image_tag ;;
  tools-tag) tools_tag ;;
  ensure)
    image="$(repository):$(image_tag)"
    tools="$(repository):$(tools_tag)"
    login
    if in_registry "$image"; then
      echo "Image $image is in the registry already: not built again."
      built=false
    else
      echo "Image $image is not in the registry yet: building it (about 13 minutes), then pushing it."
      docker build --network host --label "$SOURCE_LABEL" \
        --label "org.opencontainers.image.description=loop-linux-build: Ubuntu with the packages the Loop build needs, and this project's scripts. No Apple software, no secrets." \
        -t "$image" "$ROOT"
      bash "$CHECK" image "$image"
      retry 3 docker push -q "$image"
      built=true
    fi
    tools_built=false
    if [ "${LOOP_TOOLS_IMAGE:-}" = off ]; then
      echo "LOOP_TOOLS_IMAGE=off: no tools image; the build sets up Swift and x86Sim's tools itself."
      tools=""
    elif in_registry "$tools"; then
      echo "Tools image $tools is in the registry already: not built again."
    else
      echo "Tools image $tools is not in the registry yet: building it (about 25 minutes), then pushing it."
      free_disk
      empty="$(mktemp -d)"   # the build context: Dockerfile.tools copies nothing
      if docker build --network host --build-arg "BASE_IMAGE=$image" --label "$SOURCE_LABEL" \
           --label "org.opencontainers.image.description=loop-linux-build tools: the base image plus pinned Swift, the simulator tool and x86Sim's dev tools, which need no Xcode. No Apple software, no secrets." \
           -f "$ROOT/Dockerfile.tools" -t "$tools" "$empty"; then
        rmdir "$empty"
        bash "$CHECK" image "$tools"
        retry 3 docker push -q "$tools"
        tools_built=true
      else
        rmdir "$empty"
        echo "::warning::The tools image did not build (see the log above). This run uses the base image instead; its setup takes about 20 minutes longer. To skip the tools image, set the repository variable LOOP_TOOLS_IMAGE to off."
        tools=""
      fi
    fi
    # Public packages cost nothing; a private one counts against the account's storage, and is not what the docs say
    for i in "$image" ${tools:+"$tools"}; do
      if ! is_public "$i"; then
        echo "::warning::$i cannot be pulled without logging in: the package loop-linux-build is private. Make it public under the package's settings (docs/GITHUB-ACTIONS.md, The Docker images)."
        break
      fi
    done
    { echo "image=$image"; echo "built=$built"; echo "tools_image=$tools"; echo "tools_built=$tools_built"; } >>"${GITHUB_OUTPUT:-/dev/stdout}" ;;
  pull)
    image="${2:?usage: $0 pull IMAGE}"
    login
    retry 3 docker pull -q "$image" >/dev/null
    echo "Pulled $image" ;;
  *) echo "usage: $0 tag | tools-tag | ensure | pull IMAGE" >&2; exit 64 ;;
esac
