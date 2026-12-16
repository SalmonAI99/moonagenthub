///|
/// Write `trajectory.json` (ATIF) for every finished trial of a job from its
/// saved agent output, for trials recorded before the runner wrote it. The
/// raw `trajectory.jsonl` is left as it is.
async fn export_atif(job : String) -> Unit {
  let mut count = 0
  for id in @fs.readdir(job + "/trials", sort=true) {
    let dir = job + "/trials/" + id
    guard @fs.can_read(dir + "/result.json") else { continue }
    let trial : @trial.Trial = @json.from_json(
      @json.parse(read(dir + "/result.json")),
    )
    let json = @atif.trajectory(
      {
        id: trial.id,
        agent: trial.agent,
        model: model_of(optional(dir, "trajectory.jsonl")),
        instruction: optional(dir, "instruction.md"),
        reason: trial.outcome.reason,
        error: trial.error,
      },
      @atif.parse_output(optional(dir, "agent.stdout")),
    )
    @fs.write_file(dir + "/trajectory.json", json.stringify(indent=2))
    count += 1
  }
  println("wrote trajectory.json for \{count} trials in \{job}")
}

///|
/// The model the runner recorded in the trial's `end` event.
fn model_of(log : String) -> String {
  for line in log.split("\n") {
    if line.contains("\"end\"") {
      let record = @json.parse(line.to_owned()) catch { _ => continue }
      if record is { "event": { "type": "end", "model": String(m), .. }, .. } {
        return m
      }
    }
  }
  ""
}

///|
async fn optional(dir : String, name : String) -> String {
  if @fs.can_read(dir + "/" + name) {
    read(dir + "/" + name)
  } else {
    ""
  }
}
