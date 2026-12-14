///|
async test "exactly one invocation precedes independent grading" {
  let mut calls = 0
  let result = trial(
    () => {
      calls += 1
      0
    },
    () => {
      assert_eq(calls, 1)
      { passed: false, reward: 0.5, detail: "partial", }
    },
  )
  assert_eq(result.score.reward, 0.5)
  assert_eq(calls, 1)
}

///|
async test "nonzero agent exit cannot earn a score" {
  let mut graded = false
  let failed = try {
    trial(() => 1, () => {
      graded = true
      { passed: true, reward: 1.0, detail: "", }
    })
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed && !graded)
}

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
