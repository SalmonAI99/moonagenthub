///|
#derive(ToJson, FromJson)
pub(all) struct Score {
  passed : Bool
  reward : Double
  detail : String
}

///|
#derive(ToJson, FromJson)
pub(all) struct Outcome {
  reason : String
  steps : Int32
  score : Score
}

///|
/// Invoke exactly once. Only the verifier can award a score.
pub async fn trial(
  invoke : async () -> Int32,
  verify : async () -> Score,
) -> Outcome {
  let code = invoke()
  guard code == 0 else {
    fail("agent exited with status \{code}; see agent.stderr and agent.stdout")
  }
  { reason: "finish", steps: 0, score: verify(), }
}

///|
/// Fixed worker pool. No unbounded list of waiting tasks.
pub async fn schedule(
  count : Int32,
  concurrency : Int32,
  run : async (Int32) -> Unit,
) -> Unit {
  guard concurrency > 0 else { fail("concurrency must be positive") }
  let mut next = 0
  @async.with_task_group(fn(group) {
    for _ in 0..<concurrency.min(count) {
      group.spawn(async fn() {
        while next < count {
          let i = next
          next += 1
          run(i)
        }
      })
      |> ignore
    }
  })
}
