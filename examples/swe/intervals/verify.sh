#!/bin/sh
set -eu
export HOME=/tmp
suite=$(mktemp -d) || exit 2
cp intervals.mbtx "$suite/check.mbtx" || exit 1
cd "$suite" || exit 2
printf '\n' >> check.mbtx
cat "$MOONHARBOR_VERIFIER/check.mbt" >> check.mbtx || exit 2
moon test check.mbtx || exit 1
