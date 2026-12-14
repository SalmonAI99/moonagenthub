sed -i 's/^  intervals.sort()/  let intervals = intervals.copy()\n  intervals.sort()/; s/start < right/start <= right/; s/= (left, end)$/= (left, right.max(end))/' intervals.mbtx
