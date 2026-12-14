///|
/// Derive a single terminal state from a saved trial, without changing result.json.
pub(all) enum Status {
  Passed
  Failed
  Error(String)
}

///|
pub fn Trial::status(self : Trial) -> Status {
  if !self.error.is_empty() {
    Error(self.error)
  } else if self.outcome.score.passed {
    Passed
  } else {
    Failed
  }
}
