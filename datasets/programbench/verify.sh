#!/bin/sh
# ProgramBench grading inside the task container, in /workspace.
# Compiles the agent's submission with ./compile.sh (removing any reference or
# stale ./executable first), runs each non-ignored test branch's eval/run.sh,
# and writes a MoonHarbor per-test report to $MOONHARBOR_REPORT.
set -u
V=${MOONHARBOR_VERIFIER:?missing verifier directory}
export HOME=/tmp
export MOON_HOME=/opt/moon
export PATH="/opt/moon/bin:$PATH"
python3 "$V/verify.py" "$V" "${MOONHARBOR_REPORT:-}" < /dev/null
