///|
/// Append a runner-owned event to a trial's trajectory.
async fn emit(dir : String, event : @event.RunnerEvent) -> Unit {
  let record : Json = {
    "version": 1,
    "time_ms": @env.now(),
    "event": ToJson::to_json(event),
  }
  @fs.write_file(
    dir + "/trajectory.jsonl",
    record.stringify() + "\n",
    append=true,
    create_mode=OpenOrCreate,
  )
}

///|
/// Import completed agent streams and derive optional step metadata. Also
/// returns the parsed stdout records, for the ATIF trajectory.
async fn import_logs(
  dir : String,
  outcome : @trial.Outcome,
) -> (@trial.Outcome, Array[Json]) {
  let output = []
  let mut steps = 0
  let mut reason = outcome.reason
  let logs = StringBuilder()
  for stream in ["stdout", "stderr"] {
    let path = dir + "/agent." + stream
    if !@fs.can_read(path) {
      continue
    }
    for line in @fs.read_file(path).text().split("\n") {
      if line.is_empty() {
        continue
      }
      let event = @event.adapt(line.to_owned())
      if stream == "stdout" {
        if event is { "data": data, .. } {
          output.push(data)
        }
        match event {
          { "data": { "event": { "type": "step", .. }, .. }, .. } => steps += 1
          { "data": { "event": { "type": "step_limit", .. }, .. }, .. } if reason ==
            "finish" => reason = "step_limit"
          _ => ()
        }
      }
      let record : Json = { "version": 1, "stream": stream, "event": event }
      logs.write_string(record.stringify() + "\n")
    }
  }
  @fs.write_file(
    dir + "/trajectory.jsonl",
    logs.to_string(),
    append=true,
    create_mode=OpenOrCreate,
  )
  ({ ..outcome, steps, reason, }, output)
}

///|
/// Write the trial's trajectory in ATIF (Agent Trajectory Interchange
/// Format), next to the raw `trajectory.jsonl`.
async fn write_atif(
  dir : String,
  trial : @atif.Trial,
  output : Array[Json],
) -> Unit {
  let json = @atif.trajectory(trial, output)
  @fs.write_file(dir + "/trajectory.json.tmp", json.stringify(indent=2))
  @fs.rename(dir + "/trajectory.json.tmp", dir + "/trajectory.json")
}
