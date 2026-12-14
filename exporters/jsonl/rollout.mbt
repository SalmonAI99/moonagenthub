///|
/// One complete trial, including failed attempts, per line.
pub fn rollout(result : @trial.Trial, log : String) -> String raise {
  let entry : Json = {
    "version": 1,
    "result": ToJson::to_json(result),
    "events": @trajectory.records(log),
  }
  entry.stringify() + "\n"
}
