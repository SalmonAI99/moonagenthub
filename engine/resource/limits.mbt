///|
/// Run with the workspace owner's uid so edits work on Linux bind mounts.
/// Each network becomes one `--network` flag; `none` cannot be combined.
/// The defaults (512 MiB, one CPU, 128 processes) apply unless a task raises them.
/// With `volume=(name, dir)`, the task's volume replaces the host workspace: it
/// is mounted at `dir`, the working directory, and also at /work.
/// With `image_user=true` the container keeps the image's user, working
/// directory and Docker's default capabilities (the host workspace is still at
/// /work); only a task container asks for this.
pub async fn limits(
  name : String,
  workspace : String,
  networks~ : Array[String] = ["none"],
  volume? : (String, String),
  memory_mb~ : Int32 = 512,
  cpus~ : Double = 1.0,
  pids~ : Int32 = 128,
  image_user~ : Bool = false,
) -> Array[String] {
  let (status, uid, _) = @process.collect_output("id", ["-u"])
  guard status == 0 else { fail("cannot determine workspace owner") }
  guard !networks.is_empty() &&
    (networks.length() == 1 || !networks.contains("none")) else {
    fail("invalid container networks")
  }
  let args = ["run", "--name", name, "--label", "moonharbor.trial=" + name]
  for network in networks {
    args.push("--network=" + network)
  }
  args.append([
    "--memory=\{memory_mb}m",
    "--cpus=\{cpus}",
    "--pids-limit=\{pids}",
    "--security-opt=no-new-privileges",
  ])
  if !image_user {
    args.append(["--cap-drop=ALL", "--user", uid.text().trim().to_owned()])
  }
  match volume {
    None if image_user =>
      args.append(["--mount", "type=bind,source=" + workspace + ",target=/work"])
    None =>
      args.append([
        "--mount",
        "type=bind,source=" + workspace + ",target=/work",
        "-w",
        "/work",
      ])
    Some((source, dir)) =>
      args.append([
        "--mount",
        "type=volume,source=\{source},target=\{dir},volume-nocopy",
        "--mount",
        "type=volume,source=\{source},target=/work,volume-nocopy",
        "-w",
        dir,
      ])
  }
  args
}
