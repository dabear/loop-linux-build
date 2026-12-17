# shellcheck shell=bash
# Sourced by the build scripts (build-loop.sh, build-in-docker.sh, build-on-server.sh, get-xcode.sh,
# run-in-apple-simulator.sh) and the GitHub workflows: the short safety note printed at the start and end of every
# build and saved next to the results, the GitHub Actions run link, and the check that no signing files sit in this
# project's folder (it is copied into the Docker image and to build servers).

# The note: plain, short, the same everywhere (terminal, out/SAFETY-NOTICE.txt, the GitHub run summary).
SAFETY_LINES=(
  "This Loop was built with a toolchain that neither Apple nor LoopKit has validated (x86Sim and Swift on Linux)."
  "Test it before you rely on it. This is not medical advice: talk to your care team about any change to your therapy."
)

# safety_notice: print the note. An outer script that prints it itself sets SAFETY_NOTICE_SHOWN=1 for the scripts it
# runs (the container, the build server), so the note is not printed twice in a row.
safety_notice() {
  [ "${SAFETY_NOTICE_SHOWN:-0}" = 1 ] && return 0
  printf '!! %s\n' "${SAFETY_LINES[@]}"
}

# safety_file DIR [device]: DIR/SAFETY-NOTICE.txt, next to the results (and in the GitHub artifact)
safety_file() {
  {
    printf '%s\n' "${SAFETY_LINES[@]}"
    if [ "${2:-}" = device ]; then
      echo
      echo "This is a signed build for a real iPhone. Loop is an automated insulin dosing app: a wrong build can dose"
      echo "wrongly. Test it thoroughly (for example with a simulated pump and CGM) before you rely on it."
    fi
  } >"$1/SAFETY-NOTICE.txt"
}

# The link to this GitHub Actions run, or nothing outside GitHub Actions. CI_RUN_URL, if set, wins.
ci_run_url() {
  if [ -n "${CI_RUN_URL:-}" ]; then
    echo "$CI_RUN_URL"
  elif [ "${GITHUB_ACTIONS:-}" = true ] && [ -n "${GITHUB_RUN_ID:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    echo "${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
  fi
}

# check_no_signing_files DIR: refuse when DIR (this project's folder) holds signing material or a signing folder.
# .gitignore and .dockerignore exclude these too; this stops before they could be copied anywhere. out/ and .git are
# not copied, so they are not searched (a device build's out/Loop.ipa is expected there).
check_no_signing_files() {
  local dir="$1" found
  found="$(cd "$dir" && find . \( -path ./.git -o -path ./out \) -prune -o \
    -type d \( -name signing -o -name loop-signing -o -name .loop-linux-signing \) -print -prune -o \
    -type f \( -name '*.p12' -o -name '*.p8' -o -name '*.mobileprovision' -o -name '*.ipa' -o -name cert.password \) \
    -print 2>/dev/null | head -n 10)"
  [ -z "$found" ] && return 0
  {
    echo "error: signing files or folders are inside this project's folder ($dir):"
    sed 's/^\.\//  /' <<<"$found"
    echo "  This folder is copied into the Docker image and to build servers, so nothing is built while they are here."
    echo "  Move them to a folder outside it (README, \"Signed builds for a real iPhone\"), then run this again."
  } >&2
  return 1
}
