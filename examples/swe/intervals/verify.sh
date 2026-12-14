python - <<'PY'
from intervals import merge_intervals
assert merge_intervals([]) == []
items = [(11, 13), (-1, 6), (2, 3), (6, 8), (8, 8)]
original = items.copy()
assert merge_intervals(items) == [(-1, 8), (11, 13)]
assert items == original
PY
python -m unittest
