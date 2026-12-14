export HOME=/tmp
suite=$(mktemp -d) || exit 2
cp intervals.mbtx "$suite/check.mbtx" || exit 1
cd "$suite"
cat >> check.mbtx <<'TEST'

///|
test "empty and mixed intervals" {
  assert_eq(merge_intervals([]), [])
  let items = [(11, 13), (-1, 6), (2, 3), (6, 8), (8, 8)]
  let original = items.copy()
  assert_eq(merge_intervals(items), [(-1, 8), (11, 13)])
  assert_eq(items, original)
}
TEST
moon test check.mbtx || exit 1
