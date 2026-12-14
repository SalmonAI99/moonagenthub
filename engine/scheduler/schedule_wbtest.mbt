///|
async test "bounded workers visit each index exactly once" {
  let mut active = 0
  let mut peak = 0
  let runs = Array::make(9, 0)
  schedule(9, 3, i => {
    active += 1
    peak = peak.max(active)
    @async.sleep(5)
    runs[i] += 1
    active -= 1
  })
  assert_eq(peak, 3)
  assert_true(runs.iter().all(n => n == 1))
}
