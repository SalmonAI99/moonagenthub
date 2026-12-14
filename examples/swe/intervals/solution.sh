python - <<'PY'
from pathlib import Path
p = Path('intervals.py')
s = p.read_text().replace('intervals.sort()', 'intervals = sorted(intervals)').replace('start < ', 'start <= ').replace('][0], end)', '][0], max(result[-1][1], end))')
p.write_text(s)
PY
