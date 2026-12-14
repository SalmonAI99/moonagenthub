///|
/// Log adapter: preserve arbitrary output, including partial JSON from timeouts.
/// Never interpret an agent log as a verifier result or harness event.
fn adapt(line : String) -> Json {
  let payload = @json.parse(line) catch { _ => Json::string(line) }
  { "type": "agent", "data": payload }
}

///|
async fn emit(dir : String, event : Json) -> Unit {
  let record : Json = { "version": 1, "time_ms": @env.now(), "event": event }
  @fs.write_file(
    dir + "/trajectory.jsonl",
    record.stringify() + "\n",
    append=true,
    create_mode=OpenOrCreate,
  )
}

///|
async fn import_logs(
  dir : String,
  outcome : @engine.Outcome,
) -> @engine.Outcome {
  let mut steps = 0
  let mut reason = outcome.reason
  let logs = StringBuilder()
  for stream in ["stdout", "stderr"] {
    let path = dir + "/agent." + stream
    if !@fs.can_read(path) {
      continue
    }
    for line in read(path).split("\n") {
      if line.is_empty() {
        continue
      }
      let event = adapt(line.to_owned())
      if stream == "stdout" {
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
  { ..outcome, steps, reason, }
}

///|
async fn trial(
  root : String,
  cfg : Config,
  task : Task,
  agent : Agent,
  i : Int32,
) -> @viewer.Trial {
  let start = @env.now()
  guard @env.rand(8) is Some(nonce) else { fail("random source unavailable") }
  let id = "mh-\{start}-\{i}-\{@hex.encode(nonce)}"
  let dir = root + "/trials/" + id
  @fs.mkdir(dir)
  emit(dir, { "type": "start", "id": id, "instruction": task.instruction })
  let mut error = ""
  let outcome : @engine.Outcome = @async.with_timeout(cfg.timeout * 1000, () => {
    execute(cfg, task, agent, id, dir)
  }) catch {
    e => {
      error = "\{e}"
      {
        reason: "error",
        steps: 0,
        score: { passed: false, reward: 0.0, detail: "", },
      }
    }
  }
  let outcome = import_logs(dir, outcome)
  let result : @viewer.Trial = {
    version: 1,
    id,
    task: task.path,
    agent: agent.name,
    image: agent.image,
    elapsed_ms: @env.now() - start,
    outcome,
    error,
  }
  let json = ToJson::to_json(result)
  emit(dir, {
    "type": "end",
    "result": json,
    "model": cfg.model,
    "task_image": task.image,
  })
  @fs.write_file(dir + "/result.tmp", json.stringify())
  @fs.rename(dir + "/result.tmp", dir + "/result.json")
  let status = if error != "" {
    error
  } else if outcome.score.passed {
    "pass"
  } else {
    "fail"
  }
  println("[\{i+1}] \{agent.name} · \{task.path}: \{status}")
  result
}

///|
async fn view(root : String, export_rollouts : Bool) -> Unit {
  let config = read(root + "/job.json")
  guard @json.parse(config) is { "version": 1, .. } else {
    fail("unsupported job version")
  }
  let rows = []
  let output = root + "/rollouts.jsonl"
  if export_rollouts {
    @fs.write_file(output, "")
  }
  for id in @fs.readdir(root + "/trials", sort=true) {
    let path = root + "/trials/" + id
    if !@fs.can_read(path + "/result.json") {
      continue
    }
    let result : @viewer.Trial = @json.from_json(
      @json.parse(read(path + "/result.json")),
    )
    guard result.version == 1 else { fail("unsupported trial version") }
    let log = read(path + "/trajectory.jsonl")
    rows.push((result, log))
    if export_rollouts {
      let events : Array[Json] = []
      for line in log.split("\n") {
        if !line.is_empty() {
          events.push(@json.parse(line))
        }
      }
      let entry : Json = {
        "version": 1,
        "result": ToJson::to_json(result),
        "events": events,
      }
      @fs.write_file(
        output,
        entry.stringify() + "\n",
        append=true,
        create_mode=OpenOrCreate,
      )
    }
  }
  @fs.write_file(root + "/index.html", @viewer.render(config, rows))
  println("Report: " + @fs.realpath(root + "/index.html"))
  if export_rollouts {
    println("Rollouts: " + output)
  }
}

///|
async fn run(cfg : Config, rollout : Bool, pinned? : Agent) -> String {
  let tasks = discover(cfg.dataset)
  let agents = []
  if pinned is Some(agent) {
    agents.push(agent)
  } else {
    for name in cfg.agents {
      agents.push(resolve_agent(name))
    }
  }
  let count = tasks.length() * agents.length() * cfg.samples
  guard @env.rand(8) is Some(nonce) else { fail("random source unavailable") }
  let root = jobs_root() + "/\{@env.now()}-\{@hex.encode(nonce)}"
  @fs.mkdir(root + "/trials", recursive=true)
  let job : Json = {
    "version": 1,
    "tasks": ToJson::to_json(tasks),
    "agents": ToJson::to_json(agents),
    "config": ToJson::to_json(cfg),
    "count": count,
  }
  @fs.write_file(root + "/job.json", job.stringify(indent=2))
  println("\{count} trials → \{root}")
  let mut errors = 0
  let mut passes = 0
  @engine.schedule(count, cfg.concurrency, i => {
    let result = trial(
      root,
      cfg,
      tasks[i / agents.length() % tasks.length()],
      agents[i % agents.length()],
      i,
    )
    if result.error != "" {
      errors += 1
    } else if result.outcome.score.passed {
      passes += 1
    }
  })
  let summary : Json = {
    "version": 1,
    "total": count,
    "passed": passes,
    "errors": errors,
    "failed": count - passes - errors,
  }
  @fs.write_file(root + "/summary.json", summary.stringify())
  println(summary.stringify())
  view(root, rollout)
  if errors > 0 {
    fail("\{errors} trial errors")
  }
  root
}
