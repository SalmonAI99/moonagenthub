///|
async test "exactly one invocation precedes independent grading" {
  let mut calls = 0
  let result = run_trial(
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
    run_trial(() => 1, () => {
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
