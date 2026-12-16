///|
pub fn jobs_root() -> String {
  @env.get_env_var("MOONHARBOR_JOBS").unwrap_or(".moonharbor/jobs")
}

///|
async fn read(path : String) -> String {
  @fs.read_file(path).text()
}

///|
/// Read stored runs only; inspection never invokes Docker or a model.
async fn job_ids() -> Array[String] {
  let root = jobs_root()
  if !@fs.exists(root) {
    return []
  }
  let ids = []
  for id in @fs.readdir(root, sort=true) {
    if @fs.can_read(root + "/" + id + "/job.json") {
      ids.push(id)
    }
  }
  ids.sort_by((a, b) => b.compare(a))
  ids
}

///|
pub async fn job_path(key : String) -> String {
  if key == "latest" {
    let ids = job_ids()
    guard !ids.is_empty() else {
      fail("No jobs yet. Run ./moonharbor run --help")
    }
    return jobs_root() + "/" + ids[0]
  }
  if @fs.can_read(key + "/job.json") {
    return key
  }
  let path = jobs_root() + "/" + key
  guard @fs.can_read(path + "/job.json") else {
    fail("Job not found: " + key + ". Try ./moonharbor jobs")
  }
  path
}

///|
/// Strip terminal control codes from human-readable agent output.
fn terminal(s : String) -> String {
  let out = StringBuilder()
  for c in s {
    if c == '\n' || c == '\t' || (c >= ' ' && (c < '\u007f' || c > '\u009f')) {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn text_field(value : Json, key : String) -> String {
  match value {
    Object(fields) =>
      match fields.get(key) {
        Some(String(s)) => s
        Some(v) => v.stringify()
        None => ""
      }
    _ => ""
  }
}

///|
async fn job_info(path : String) -> Json {
  let job = @json.parse(read(path + "/job.json"))
  guard job is { "version": 1, "config": config, "count": count, .. } else {
    fail("Invalid or unsupported job: " + path)
  }
  let id = @fs.realpath(path).split("/").collect().last().unwrap().to_owned()
  let summary = if @fs.can_read(path + "/summary.json") {
    @json.parse(read(path + "/summary.json"))
  } else {
    Json::null()
  }
  {
    "id": id,
    "dataset": text_field(config, "dataset"),
    "model": text_field(config, "model"),
    "count": count,
    "summary": summary,
  }
}

///|
fn job_line(info : Json) -> String {
  let summary = match info {
    { "summary": Null, .. } => "incomplete"
    { "summary": s, .. } =>
      text_field(s, "passed") +
      "/" +
      text_field(info, "count") +
      " passed · " +
      text_field(s, "errors") +
      " errors"
    _ => "unknown"
  }
  let model = text_field(info, "model")
  text_field(info, "id") +
  "  " +
  summary +
  "  " +
  text_field(info, "dataset") +
  (if model.is_empty() { "" } else { "  model=" + model })
}

///|
pub async fn jobs(json : Bool) -> Unit {
  let rows = []
  for id in job_ids() {
    let info = job_info(jobs_root() + "/" + id)
    if json {
      rows.push(info)
    } else {
      println(terminal(job_line(info)))
    }
  }
  if json {
    println(ToJson::to_json(rows).stringify())
  }
}

///|
pub async fn show_job(key : String, json : Bool) -> Unit {
  let root = job_path(key)
  let info = job_info(root)
  if !json {
    println(terminal(job_line(info)))
  }
  let rows : Array[Json] = []
  for id in @fs.readdir(root + "/trials", sort=true) {
    let path = root + "/trials/" + id + "/result.json"
    if !@fs.can_read(path) {
      rows.push({ "id": id, "status": "incomplete" })
      if !json {
        println(terminal(id + "  incomplete"))
      }
      continue
    }
    let result = @json.parse(read(path))
    let t : @trial.Trial = @json.from_json(result)
    rows.push(result)
    if !json {
      let status = match t.status() {
        Error(message) => "ERROR: " + message
        Passed => "PASS"
        Failed => "FAIL"
      }
      println(
        terminal("\{id}  \{t.agent}  \{t.task}  \{t.elapsed_ms} ms  \{status}"),
      )
    }
  }
  if json {
    let report : Json = { "job": info, "trials": rows }
    println(report.stringify())
  }
}

///|
fn millis(record : Json) -> UInt64? {
  let value = text_field(record, "time_ms")
  if value.is_empty() {
    return None
  }
  let n : UInt64 = @json.from_json(Json::string(value)) catch {
    _ => return None
  }
  Some(n)
}

///|
/// Preserve source attribution even when agent data looks like a runner event.
fn timeline_line(record : Json, start : UInt64?) -> String {
  guard record is { "event": event, .. } else { return record.stringify() }
  let mut time = millis(record)
  let line = match event {
    { "type": "start", "instruction": String(s), .. } =>
      "TASK   " + s.trim().to_owned()
    { "type": "agent", "data": data, .. } => {
      if millis(data) is Some(t) {
        time = Some(t)
      }
      let stream = text_field(record, "stream")
      match data {
        {
          "event": {
            "type": "shell",
            "command": String(cmd),
            "output": String(output),
            ..
          } as e,
          ..
        } if stream == "stdout" => {
          let extra = if output.is_empty() {
            ""
          } else {
            "\n" + output.trim_end().to_owned()
          }
          "SHELL  exit=" +
          text_field(e, "code") +
          "  $ " +
          cmd.trim().to_owned() +
          extra
        }
        { "event": { "type": "step", "response": String(reply), .. } as e, .. } if stream ==
          "stdout" =>
          "MODEL  #" + text_field(e, "index") + "  " + reply.trim().to_owned()
        {
          "event": {
            "type": "tool",
            "name": String(name),
            "output": String(output),
            ..
          } as e,
          ..
        } if stream == "stdout" => {
          let label = text_field(e, "description")
          let failed = if e is { "error": true, .. } { "  error" } else { "" }
          let extra = if output.is_empty() {
            ""
          } else {
            "\n" + output.trim_end().to_owned()
          }
          "TOOL   " + name + failed + "  " + label + extra
        }
        String(s) => stream + "  " + s
        _ => stream + "  " + data.stringify()
      }
    }
    {
      "type": "end",
      "result": { "error": String(err), "outcome": { "score": score, .. }, .. },
      ..
    } => {
      let status = if err != "" {
        "ERROR  " + err
      } else if score is { "passed": true, .. } {
        "PASS"
      } else {
        "FAIL"
      }
      let detail = text_field(score, "detail")
      let tests = match score {
        {
          "tests": { "passed": Number(p, ..), "failed": Number(f, ..), .. },
          ..
        } => "  tests=\{p.to_int()}/\{(p + f).to_int()}"
        _ => ""
      }
      status +
      "  reward=" +
      text_field(score, "reward") +
      tests +
      (if detail.is_empty() { "" } else { "\n" + detail })
    }
    _ => event.stringify()
  }
  let prefix = if start is Some(s) && time is Some(t) && t >= s {
    "+\{t-s} ms"
  } else {
    "-"
  }
  terminal(prefix + "  " + line)
}

///|
pub async fn trace(trial : String?, job : String?, json : Bool) -> Unit {
  let mut root = ""
  if job is None && trial is Some(id) {
    guard !id.contains("/") && id.has_prefix("mh-") else {
      fail("Expected a trial ID from ./moonharbor show")
    }
    for key in job_ids() {
      let candidate = jobs_root() + "/" + key
      if @fs.can_read(candidate + "/trials/" + id + "/trajectory.jsonl") {
        root = candidate
        break
      }
    }
    guard root != "" else { fail("Trial not found: " + id) }
  } else {
    root = job_path(job.unwrap_or("latest"))
  }
  let ids = @fs.readdir(root + "/trials", sort=true)
  let id = if trial is Some(key) {
    key
  } else {
    guard ids.length() == 1 else {
      fail("Specify a trial ID. List trials with ./moonharbor show " + root)
    }
    ids[0]
  }
  guard ids.contains(id) else { fail("Trial not found: " + id) }
  let log = read(root + "/trials/" + id + "/trajectory.jsonl")
  let mut start = None
  let rows = @trajectory.records(log)
  if json {
    println(ToJson::to_json(rows).stringify())
    return
  }
  for record in rows {
    if record is { "event": { "type": "start", .. }, .. } {
      start = millis(record)
    }
    println(timeline_line(record, start))
  }
}
