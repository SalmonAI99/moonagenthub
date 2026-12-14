///|
/// Decode the recorded JSONL stream without discarding unknown event fields.
pub fn records(log : String) -> Array[Json] raise {
  let events = []
  for line in log.split("\n") {
    if !line.is_empty() {
      events.push(@json.parse(line))
    }
  }
  events
}
