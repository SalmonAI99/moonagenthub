test -f sorted.txt && test "$(cat sorted.txt)" = "$(printf '%s\n' -1 3 23 42)"
