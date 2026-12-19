#!/usr/bin/env bash
# Checks that no Apple software is in a Docker image of this project before it is pushed: no Xcode or Xcode.xip, no iOS
# SDK or simulator runtime, and nothing x86Sim makes from them (its Darwin SDK and the cache of it, Apple's simulator
# parts, Xcode's device models). Apple's license does not allow passing them on, and the images are public. Xcode only
# ever comes in at run time, mounted read-only.
#
#   no-apple-software.sh image IMAGE   every path in IMAGE (docker create and docker export: nothing in it is run)
#   no-apple-software.sh list          a list of paths on standard input, one per line
# Exits 1 and names what it found; 0 when there is nothing.
set -euo pipefail

# Paths that are Apple software or made from it (extended regular expressions, case-insensitive, anywhere in the path)
PATTERNS=(
  '\.xip$'                                                     # Xcode.xip
  '(^|/)xcode[^/]*\.app(/|$)'                                  # Xcode.app, Xcode_27.app
  '\.simruntime(/|$)'                                          # an iOS simulator runtime
  '(^|/)runtimeroot(/|$)'                                      # the inside of one
  '(^|/)(iphoneos|iphonesimulator|watchos|watchsimulator|appletvos|appletvsimulator|xros|xrsimulator)[0-9.]*\.sdk(/|$)'
  '(^|/)darwin\.artifactbundle(/|$)'                           # x86Sim's Darwin SDK (~/.swiftpm/swift-sdks)
  '(^|/)\.cache/xtool/darwin'                                  # its cache of that SDK
  '(^|/)xcode-apple-sdk-src(/|$)'                              # the Xcode.app x86Sim builds the SDK from
  '(^|/)\.local/share/x86sim/(applesim|devicemodels)(/|$)'     # Apple's simulator parts, Xcode's device models
)

check_list() {
  local hits
  hits="$(grep -iE -f <(printf '%s\n' "${PATTERNS[@]}") || true)"
  if [ -n "$hits" ]; then
    echo "::error::Apple software found ($(printf '%s\n' "$hits" | wc -l | tr -d ' ') paths): it must never be in an image. The first ones:" >&2
    printf '%s\n' "$hits" | head -n 20 | sed 's/^/   /' >&2
    return 1
  fi
  echo "No Apple software found (no Xcode, Xcode.xip, iOS SDK, simulator runtime, or anything x86Sim makes from them)."
}

case "${1:-}" in
  list) check_list ;;
  image)
    image="${2:?usage: $0 image IMAGE}"
    cid="$(docker create "$image" /bin/true)"
    trap 'docker rm -f "$cid" >/dev/null 2>&1 || true' EXIT
    echo "Checking every path in $image for Apple software"
    docker export "$cid" | tar -tf - | check_list ;;
  *) echo "usage: $0 image IMAGE | list" >&2; exit 64 ;;
esac
