#!/bin/sh
set -eu
export HOME=/tmp
assets=${MOONHARBOR_VERIFIER:?missing verifier directory}
suite=$(mktemp -d) || exit 2
cd "$suite" || exit 2
tar -xzf "$assets/suite.tar.gz" || exit 2
exec moon run --target-dir "$suite/_build/verifier" "$assets/verify.mbtx"
