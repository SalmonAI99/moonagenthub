///|
/// Invoke exactly once. Only the verifier can award a score.
pub async fn run_trial(
  invoke : async () -> Int32,
  verify : async () -> @score.Score,
) -> @trial.Outcome {
  let code = invoke()
  guard code == 0 else {
    fail("agent exited with status \{code}; see agent.stderr and agent.stdout")
  }
  { reason: "finish", steps: 0, score: verify(), }
}
