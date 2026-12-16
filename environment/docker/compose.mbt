///|
/// The task's sidecar services (for example an evaluation server) run as one
/// Compose project per trial. The project's default network is internal: the
/// services reach each other and the task container, never the internet.
/// MoonHarbor still starts the task container and agents itself, with its own
/// limits, and attaches them to this network.
pub fn services_network(id : String) -> String {
  id + "-services"
}

///|
/// Run `docker compose` for one trial. The task's file comes first, then a
/// generated override that names the project and locks its default network.
async fn compose(
  id : String,
  file : String,
  override_file : String,
  env : Map[String, String],
  args : Array[String],
) -> (Int32, String, String) {
  // Relative paths in the task's file resolve against its own directory.
  let base = match file.rev_find("/") {
    Some(i) if i > 0 => file[:i].to_owned()
    _ => "/"
  }
  let all = [
    "compose", "-p", id, "-f", file, "-f", override_file, "--project-directory",
    base,
  ]
  all.append(args)
  let (code, out, err) = @process.collect_output("docker", all, extra_env=env)
  (code, out.text(), err.text())
}

///|
/// Start the services, wait until they are running and healthy, then call
/// `run` with the network name. Service logs are saved to `<dir>/services.log`
/// and the project is removed afterwards, including its volumes.
///
/// The compose file may use `${MOONHARBOR_WORKSPACE}` (host path of the trial
/// workspace), `${MOONHARBOR_TASK}` (task directory), `${MOONHARBOR_UID}` and
/// `${MOONHARBOR_TRIAL}`.
pub async fn[X] with_services(
  id : String,
  file : String,
  task : String,
  dir : String,
  workspace : String,
  run : async (String) -> X,
) -> X {
  let network = services_network(id)
  let override_json : Json = {
    "networks": {
      "default": {
        "name": network,
        "internal": true,
        "driver_opts": {
          "com.docker.network.bridge.gateway_mode_ipv4": "isolated",
        },
        "labels": { "moonharbor.trial": id },
      },
    },
  }
  let override_file = dir + "/compose.override.json"
  @fs.write_file(override_file, override_json.stringify())
  let (status, uid, _) = @process.collect_output("id", ["-u"])
  guard status == 0 else { fail("cannot determine workspace owner") }
  let env : Map[String, String] = {
    "MOONHARBOR_WORKSPACE": workspace,
    "MOONHARBOR_TASK": @fs.realpath(task),
    "MOONHARBOR_UID": uid.text().trim().to_owned(),
    "MOONHARBOR_TRIAL": id,
  }
  defer down(id, file, override_file, env, dir)
  let (code, out, err) = compose(id, file, override_file, env, [
    "up", "-d", "--wait", "--wait-timeout", "900",
  ])
  guard code == 0 else {
    fail(
      "task services failed to start; see services.log: " +
      network_hint(err + out),
    )
  }
  run(network)
}

///|
async fn down(
  id : String,
  file : String,
  override_file : String,
  env : Map[String, String],
  dir : String,
) -> Unit nocancel {
  @async.protect_from_cancel(async fn() {
    let (_, logs, logs_err) = compose(id, file, override_file, env, [
      "logs", "--no-color", "--timestamps",
    ])
    @fs.write_file(dir + "/services.log", logs + logs_err) catch {
      _ => ()
    }
    let (code, _, err) = compose(id, file, override_file, env, [
      "down", "--volumes", "--remove-orphans", "--timeout", "2",
    ])
    if code != 0 {
      println("Service cleanup failed: " + id + " " + err)
    }
  })
}
