///|
/// Start the user program once. There is no request/response channel.
async fn invoke(
  cfg : Config,
  task : @task.Task,
  agent : Agent,
  id : String,
  dir : String,
  services : String?,
  volume? : (String, String),
  exec? : String,
) -> Int32 {
  let work = dir + "/workspace"
  let instruction = dir + "/instruction.md"
  let vars : Map[String, String] = {
    "MOONHARBOR_MODEL": cfg.model,
    "MOONHARBOR_STEPS": cfg.steps.to_string(),
    "MOONHARBOR_TRIAL": id,
    // The project directory in the task container; /work is the same files.
    "MOONHARBOR_WORKDIR": if volume is Some((_, d)) {
      d
    } else {
      "/work"
    },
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
      // Task services are reachable from the agent as from the task container.
      async fn launch(network : String) -> Int32 {
        let name = id + "-agent"
        let networks = match services {
          None => [network]
          Some(net) if network == "none" || network == net => [net]
          Some(net) => [network, net]
        }
        let args = @resource.limits(name, work, networks~, volume?)
        args.append(tools_mount(task))
        if exec is Some(v) {
          args.append(@docker.exec_agent_mounts(v, dir))
        }
        args.append([
          "--mount",
          "type=bind,source=" + instruction + ",target=/instruction.md,readonly",
        ])
        vars["MOONHARBOR_INSTRUCTION"] = "/instruction.md"
        for key, value in vars {
          args.append(["-e", key + "=" + value])
        }
        if cfg.inference_only {
          // Agents see the relay in place of each configured upstream.
          args.append(["-e", "MOONHARBOR_INFERENCE_ONLY=1"])
          if cfg.forward.contains("OPENAI_BASE_URL") {
            args.append([
              "-e", "OPENAI_BASE_URL=http://inference:8080/v1", "-e", "OPENAI_API_KEY=relay-local",
            ])
          }
          if cfg.forward.contains("ANTHROPIC_BASE_URL") ||
            cfg.forward.contains("ANTHROPIC_API_KEY") {
            args.append([
              "-e", "ANTHROPIC_BASE_URL=http://inference:8080", "-e", "ANTHROPIC_API_KEY=relay-local",
            ])
          }
        }
        for key in cfg.forward {
          if cfg.inference_only && @docker.relay_vars.contains(key) {
            continue
          }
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
      if cfg.inference_only {
        @docker.with_inference(id, cfg.model, cfg.forward, launch, services?)
      } else {
        launch(if cfg.network { "bridge" } else { "none" })
      }
    }
  }
}
