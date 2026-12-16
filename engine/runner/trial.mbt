///|
pub async fn trial(
  root : String,
  cfg : Config,
  task : @task.Task,
  agent : Agent,
  i : Int32,
) -> @trial.Trial {
  let start = @env.now()
  guard @env.rand(8) is Some(nonce) else { fail("random source unavailable") }
  let id = "mh-\{start}-\{i}-\{@hex.encode(nonce)}"
  let dir = root + "/trials/" + id
  @fs.mkdir(dir)
  emit(dir, Start(id~, instruction=task.instruction))
  let mut error = ""
  let outcome : @trial.Outcome = @async.with_timeout(cfg.timeout * 1000, () => {
    execute(cfg, task, agent, id, dir)
  }) catch {
    e => {
      error = "\{e}"
      {
        reason: "error",
        steps: 0,
        score: { passed: false, reward: 0.0, detail: "", tests: None, },
      }
    }
  }
  let (outcome, output) = import_logs(dir, outcome)
  let result : @trial.Trial = {
    version: 1,
    id,
    task: task.path,
    agent: agent.name,
    image: agent.image,
    elapsed_ms: @env.now() - start,
    outcome,
    error,
  }
  write_atif(
    dir,
    {
      id,
      agent: agent.name,
      model: cfg.model,
      instruction: task.instruction,
      reason: outcome.reason,
      error,
    },
    output,
  ) catch {
    e => println("note: \{id}: trajectory.json not written: \{e}")
  }
  let json = ToJson::to_json(result)
  emit(dir, End(result~, model=cfg.model, task_image=task.image))
  @fs.write_file(dir + "/result.tmp", json.stringify())
  @fs.rename(dir + "/result.tmp", dir + "/result.json")
  let status = match result.status() {
    Error(message) => message
    Passed => "pass"
    Failed => "fail"
  }
  println("[\{i+1}] \{agent.name} · \{task.path}: \{status}")
  result
}

///|
async fn execute(
  cfg : Config,
  task : @task.Task,
  agent : Agent,
  id : String,
  dir : String,
) -> @trial.Outcome {
  let root = @fs.realpath(dir)
  let work = root + "/workspace"
  @fs.mkdir(work)
  @fs.write_file(root + "/instruction.md", task.instruction)
  if @fs.exists(task.path + "/workspace") {
    let source = @fs.realpath(task.path + "/workspace")
    guard @process.run("cp", ["-R", source + "/.", work]) == 0 else {
      fail("workspace copy failed")
    }
  }
  if task.compose == "" {
    start(cfg, task, agent, id, root, None)
  } else {
    @docker.with_services(id, task.compose, task.path, root, work, network => {
      start(cfg, task, agent, id, root, Some(network))
    })
  }
}

///|
/// Start the task container, run the agent once, then grade. With task
/// services, the task container joins their internal network instead of none.
async fn start(
  cfg : Config,
  task : @task.Task,
  agent : Agent,
  id : String,
  root : String,
  services : String?,
) -> @trial.Outcome {
  let networks = match services {
    Some(network) => [network]
    None => ["none"]
  }
  let args = @resource.limits(id, root + "/workspace", networks~)
  args.append(tools_mount(task))
  args.append([
    "-d",
    "--entrypoint",
    "/bin/sh",
    task.image,
    "-c",
    "exec sleep infinity",
  ])
  defer @docker.cleanup(id)
  @docker.checked(args) |> ignore
  run_trial(() => invoke(cfg, task, agent, id, root, services), () => {
    @submission.verify(id, task.path, root)
  })
}

///|
/// A task's optional `tools/` directory (for example a submission client) is
/// mounted read-only at /moonharbor/tools in the task and agent containers.
async fn tools_mount(task : @task.Task) -> Array[String] {
  let tools = task.path + "/tools"
  guard @fs.exists(tools) && @fs.kind(tools, follow_symlink=false) is Directory else {
    return []
  }
  [
    "--mount",
    "type=bind,source=" +
    @fs.realpath(tools) +
    ",target=/moonharbor/tools,readonly",
  ]
}
