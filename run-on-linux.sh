#!/usr/bin/env bash
# On a Linux computer: set up (once) and build Loop, unattended. Pass the Xcode to take the iOS SDK from:
#   XCODE_SRC=~/Downloads/Xcode_27.xip ./run-on-linux.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
"$HERE/setup-linux.sh"
"$HERE/build-loop.sh"
