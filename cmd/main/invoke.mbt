///|
/// Start the user program once. There is no request/response channel.
async fn invoke(
  cfg : Config,
  task : Task,
  agent : Agent,
  id : String,
  dir : String,
) -> Int32 {
  let work = dir + "/workspace"
  let instruction = dir + "/instruction.md"
  let stdout = @process.redirect_to_file(dir + "/agent.stdout")
  let stderr = @process.redirect_to_file(dir + "/agent.stderr")
  let stdin = @process.redirect_from_file("/dev/null")
  let vars : Map[String, String] = {
    "MOONHARBOR_MODEL": cfg.model,
    "MOONHARBOR_STEPS": cfg.steps.to_string(),
    "MOONHARBOR_TRIAL": id,
  }
  match agent.transport {
    Builtin =>
      if agent.name == "oracle" {
        @process.run(
          "docker",
          ["exec", "-i", id, "/bin/sh", "-e"],
          stdin=@process.redirect_from_file(task.path + "/solution.sh"),
          stdout~,
          stderr~,
        )
      } else {
        0
      }
    Local(exe) => {
      vars["MOONHARBOR_INSTRUCTION"] = instruction
      vars["MOONHARBOR_TASK_CONTAINER"] = id
      @process.run(
        exe,
        [],
        cwd=work,
        extra_env=vars,
        stdin~,
        stdout~,
        stderr~,
        cancel_handler=@process.hard_cancel(),
      )
    }
    Docker => {
      let name = id + "-agent"
      let args = limits(name, work, network=cfg.network)
      args.append([
        "--mount",
        "type=bind,source=" + instruction + ",target=/instruction.md,readonly",
      ])
      vars["MOONHARBOR_INSTRUCTION"] = "/instruction.md"
      for key, value in vars {
        args.append(["-e", key + "=" + value])
      }
      for key in cfg.forward {
        args.append(["-e", key])
      }
      args.push(agent.image)
      defer cleanup(name)
      @process.run(
        "docker",
        args,
        stdin~,
        stdout~,
        stderr~,
        cancel_handler=@process.hard_cancel(),
      )
    }
  }
}

///|
async fn execute(
  cfg : Config,
  task : Task,
  agent : Agent,
  id : String,
  dir : String,
) -> @engine.Outcome {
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
  let args = limits(id, work)
  args.append([
    "-d",
    "--entrypoint",
    "/bin/sh",
    task.image,
    "-c",
    "exec sleep infinity",
  ])
  defer cleanup(id)
  checked(args) |> ignore
  @engine.trial(() => invoke(cfg, task, agent, id, root), () => {
    verify(id, task.path + "/verify.sh")
  })
}
