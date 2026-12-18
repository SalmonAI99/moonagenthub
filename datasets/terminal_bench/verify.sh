#!/bin/sh
# Terminal-Bench grading in the task container, as the image's user, in its
# working directory. Upstream's tests/ go to /tests and test.sh runs unchanged;
# its 0/1 reward in /logs/verifier/reward.txt becomes the exit status.
set -u
V=${MOONHARBOR_VERIFIER:?missing verifier directory}
# Start clean: nothing the agent left at these paths may count.
rm -rf /tests /logs/verifier || exit 2
mkdir -p /logs/verifier /logs/agent || exit 2
cp -R "$V/tests" /tests || exit 2
# This script arrives on stdin: keep test.sh and its children off it.
bash /tests/test.sh < /dev/null
code=$?
[ -f /logs/verifier/reward.txt ] || { echo "verifier error: no reward.txt (test.sh exit $code)"; exit 2; }
reward=$(tr -d ' \t\r\n' < /logs/verifier/reward.txt)
case $reward in
  1|1.0) exit 0 ;;
  0|0.0) exit 1 ;;
  *) echo "verifier error: unexpected reward '$reward'"; exit 2 ;;
esac
