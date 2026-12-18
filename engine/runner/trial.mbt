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
  if task.workdir != "" {
    // Discovery rejects workdir with compose, so there are no services here.
    @docker.with_workdir(id, task.image, task.workdir, platform=task.platform, volume => {
      start(cfg, task, agent, id, root, None, volume=(volume, task.workdir))
    })
  } else if task.exec {
    // Discovery rejects exec with compose or workdir.
    @docker.with_exec(id, root, exec => {
      start(cfg, task, agent, id, root, None, exec~)
    })
  } else if task.compose == "" {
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
  volume? : (String, String),
  exec? : String,
) -> @trial.Outcome {
  let networks = match services {
    Some(network) => [network]
    None if task.internet => ["bridge"]
    None => ["none"]
  }
  let { memory_mb, cpus, pids, } = task.resources
  let args = @resource.limits(
    id,
    root + "/workspace",
    networks~,
    memory_mb~,
    cpus~,
    pids~,
    volume?,
    image_user=task.image_user,
  )
  args.append(tools_mount(task))
  if exec is Some(v) {
    args.append(@docker.exec_task_mounts(v))
  }
  if task.platform != "" {
    args.append(["--platform", task.platform])
  }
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
  if exec is Some(_) {
    @docker.start_dispatcher(id)
  }
  // The project as the agent finds it, if it is a git repository, for model.patch.
  let base = if volume is Some(_) { snapshot(id) } else { "" }
  run_trial(
    () => invoke(cfg, task, agent, id, root, services, volume?, exec?),
    () => {
      // Before grading: verifiers may change the tree (reset tests, apply patches).
      if base != "" {
        save_patch(id, base, root)
      }
      if task.verifier_image != "" {
        separate_verify(task, id, root)
      } else {
        @submission.verify(id, task.path, root)
      }
    },
  )
}

///|
/// Stage every file that git does not ignore, tracked or not, in a scratch
/// index, so the repository's own index is untouched. `$1` is the command to
/// run on the staged tree.
let stage_script =
  #|set -e
  #|tmp=$(mktemp -d)
  #|trap 'rm -rf "$tmp"' EXIT
  #|idx=$(git rev-parse --git-path index)
  #|if [ -f "$idx" ]; then cp "$idx" "$tmp/index"; fi
  #|export GIT_INDEX_FILE="$tmp/index"
  #|git add -A
  #|

///|
/// The tree of the project directory before the agent starts, including
/// untracked files the image already has, or empty when the directory is not
/// a git repository or the image has no git.
async fn snapshot(id : String) -> String {
  let (code, out, _) = @docker.docker([
    "exec",
    id,
    "/bin/sh",
    "-c",
    stage_script + "git write-tree",
  ])
  if code == 0 {
    out.trim().to_owned()
  } else {
    ""
  }
}

///|
let max_patch_bytes : Int32 = 64 * 1024 * 1024

///|
/// Save the agent's changes, including new files and commits, as a binary-safe
/// diff against the snapshot taken before it started. A failure is noted, not
/// fatal: the verifier still grades the files themselves.
async fn save_patch(id : String, base : String, root : String) -> Unit {
  let (code, out, err) = @docker.docker([
    "exec",
    id,
    "/bin/sh",
    "-c",
    stage_script + "git diff --cached --binary \"$1\"",
    "sh",
    base,
  ])
  if code != 0 {
    println("note: \{id}: model.patch not written: \{err.trim()}")
  } else if out.length() > max_patch_bytes {
    println("note: \{id}: model.patch not written: larger than 64 MiB")
  } else {
    @fs.write_file(root + "/model.patch", out)
  }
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
