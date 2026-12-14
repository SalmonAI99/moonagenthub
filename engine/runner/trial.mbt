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
        score: { passed: false, reward: 0.0, detail: "", },
      }
    }
  }
  let outcome = import_logs(dir, outcome)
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
  let args = @resource.limits(id, work)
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
  run_trial(() => invoke(cfg, task, agent, id, root), () => {
    @submission.verify(id, task.path + "/verify.sh")
  })
}
