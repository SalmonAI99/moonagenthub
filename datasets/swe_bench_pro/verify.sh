#!/bin/sh
# SWE-bench Pro grading in the task container, as the workspace owner, in /app.
# Runs upstream's tests/test.sh unchanged except for its /tests and
# /logs/verifier paths, then turns upstream's output.json into a MoonHarbor
# per-test report for the fail_to_pass and pass_to_pass tests.
set -u
V=${MOONHARBOR_VERIFIER:?missing verifier directory}
# The images expect root's HOME; npm, go and pip need a writable one.
export HOME=/tmp
mkdir -p "$V/logs" || exit 2
sed -e "s#/tests/#$V/#g" -e "s#/logs/verifier#$V/logs#g" "$V/test.sh" > "$V/run-test.sh" || exit 2
# This script arrives on stdin: keep children (npm, test runners) off it.
bash "$V/run-test.sh" < /dev/null
code=$?
# No output.json means the tests never produced results: a harness error.
[ -f "$V/logs/output.json" ] || { echo "verifier error: no output.json (test.sh exit $code)"; exit 2; }
python3 "$V/report.py" "$V/logs/output.json" "$V/config.json" "${MOONHARBOR_REPORT:-/dev/null}" < /dev/null || exit 2
[ "$code" -eq 0 ] && exit 0
exit 1
