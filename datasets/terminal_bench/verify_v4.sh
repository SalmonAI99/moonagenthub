#!/bin/sh
# Terminal-Bench 4 grading in the task's separate verifier container, which
# has upstream's tests baked in at /tests and the task's artifacts restored at
# their paths. test.sh runs unchanged; its reward.txt becomes the exit status:
# 1 passes, any other number fails, no reward is a verifier error.
set -u
mkdir -p /logs/verifier || exit 2
rm -f /logs/verifier/reward.txt
# This script arrives on stdin: keep test.sh and its children off it.
bash /tests/test.sh < /dev/null
code=$?
[ -f /logs/verifier/reward.txt ] || { echo "verifier error: no reward.txt (test.sh exit $code)"; exit 2; }
reward=$(tr -d ' \t\r\n' < /logs/verifier/reward.txt)
echo "reward: $reward"
case $reward in
  1|1.0|1.00) exit 0 ;;
  ''|*[!0-9.]*) echo "verifier error: unexpected reward '$reward'"; exit 2 ;;
  *) exit 1 ;;
esac
