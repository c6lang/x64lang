#!/bin/sh
# demo/rtld-m1/run.sh -- build and run the runtime loader E2E demo.
set -eu
HERE=$(CDPATH= cd "$(dirname "$0")" && pwd)
sh "$HERE/build.sh"
exec node "$HERE/host.mjs"
