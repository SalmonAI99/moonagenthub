///|
/// Run with the workspace owner's uid so edits work on Linux bind mounts.
/// Each network becomes one `--network` flag; `none` cannot be combined.
pub async fn limits(
  name : String,
  workspace : String,
  networks~ : Array[String] = ["none"],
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
    "--memory=512m",
    "--cpus=1",
    "--pids-limit=128",
    "--cap-drop=ALL",
    "--security-opt=no-new-privileges",
    "--user",
    uid.text().trim().to_owned(),
    "--mount",
    "type=bind,source=" + workspace + ",target=/work",
    "-w",
    "/work",
  ])
  args
}
