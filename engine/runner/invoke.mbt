///|
/// Start the user program once. There is no request/response channel.
async fn invoke(
  cfg : Config,
  task : @task.Task,
  agent : Agent,
  id : String,
  dir : String,
) -> Int32 {
  let work = dir + "/workspace"
  let instruction = dir + "/instruction.md"
  let vars : Map[String, String] = {
    "MOONHARBOR_MODEL": cfg.model,
    "MOONHARBOR_STEPS": cfg.steps.to_string(),
    "MOONHARBOR_TRIAL": id,
  }
  match agent.transport {
    Local(exe) => {
      vars["MOONHARBOR_INSTRUCTION"] = instruction
      vars["MOONHARBOR_TASK_CONTAINER"] = id
      @local.invoke(exe, dir, vars)
    }
    Builtin =>
      if agent.name == "oracle" {
        @process.run(
          "docker",
          ["exec", "-i", id, "/bin/sh", "-e"],
          stdin=@process.redirect_from_file(task.path + "/solution.sh"),
          stdout=@process.redirect_to_file(dir + "/agent.stdout"),
          stderr=@process.redirect_to_file(dir + "/agent.stderr"),
        )
      } else {
        0
      }
    Docker => {
      let name = id + "-agent"
      let args = @resource.limits(name, work, network=cfg.network)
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
      defer @docker.cleanup(name)
      @process.run(
        "docker",
        args,
        stdin=@process.redirect_from_file("/dev/null"),
        stdout=@process.redirect_to_file(dir + "/agent.stdout"),
        stderr=@process.redirect_to_file(dir + "/agent.stderr"),
        cancel_handler=@process.hard_cancel(),
      )
    }
  }
}
