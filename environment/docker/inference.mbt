///|
/// Point at the usual cause when Docker cannot allocate a subnet.
pub fn network_hint(err : String) -> String {
  if err.contains("address pools") {
    err +
    "\nDocker has no free subnets: remove unused networks (docker network prune) or set default-address-pools in the Docker daemon configuration."
  } else {
    err
  }
}

///|
async fn create_network(args : Array[String]) -> Unit {
  let (code, _, err) = docker(["network", "create", ..args])
  guard code == 0 else {
    fail("docker network create failed: " + network_hint(err))
  }
}

///|
/// Networks are unique to the trial, including the relay's outbound network.
async fn drop_network(name : String) -> Unit nocancel {
  @async.protect_from_cancel(async fn() {
    let (code, _, err) = docker(["network", "rm", name])
    if code != 0 {
      println("Network cleanup failed: " + err)
    }
  })
}

///|
/// The only host variables the relay accepts: model endpoints and their keys.
pub let relay_vars : Array[String] = [
  "OPENAI_BASE_URL", "OPENAI_API_KEY", "ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY",
]

///|
/// Only the trusted relay has an outbound route. It has no agent workspace.
///
/// With task services, the relay joins their network, which is already
/// internal with an isolated gateway, instead of a new one: each trial then
/// uses two networks, not three, from Docker's limited address pools.
///
/// `upstream` names the host variables the relay receives, among
/// `OPENAI_BASE_URL`, `OPENAI_API_KEY`, `ANTHROPIC_BASE_URL` and
/// `ANTHROPIC_API_KEY`.
pub async fn with_inference(
  id : String,
  model : String,
  upstream : Array[String],
  run : async (String) -> Int32,
  services? : String,
) -> Int32 {
  let outside = id + "-outbound"
  let relay = id + "-relay"
  let label = "moonharbor.trial=" + id
  let source = @fs.realpath("environment/docker/relay.mbtx")
  let inside = match services {
    Some(network) => network
    None => {
      let inside = id + "-isolated"
      create_network([
        "--label", label, "--internal", "--opt", "com.docker.network.bridge.gateway_mode_ipv4=isolated",
        inside,
      ])
      inside
    }
  }
  defer (if services is None { drop_network(inside) })
  create_network(["--label", label, outside])
  defer drop_network(outside)
  let args = [
    "run",
    "-d",
    "--name",
    relay,
    "--label",
    label,
    "--network",
    "name=" + inside + ",alias=inference",
    "--network",
    outside,
    "--user",
    "65534:65534",
    "--cap-drop=ALL",
    "--security-opt=no-new-privileges",
    "--memory=512m",
    "--pids-limit=64",
    "-w",
    "/tmp",
    "--mount",
    "type=bind,source=" + source + ",target=/relay.mbtx,readonly",
    "-e",
    "MOONHARBOR_MODEL=" + model,
  ]
  for name in upstream {
    if relay_vars.contains(name) {
      args.append(["-e", name])
    }
  }
  args.append([
    "moonharbor-swe-agi:local", "moon", "run", "--target-dir", "/tmp/build", "/relay.mbtx",
  ])
  defer cleanup(relay)
  checked(args) |> ignore
  checked([
    "exec", relay, "sh", "-c", "for i in $(seq 1 100); do test -f /tmp/ready && exit 0; sleep 0.1; done; exit 1",
  ])
  |> ignore
  run(inside)
}
