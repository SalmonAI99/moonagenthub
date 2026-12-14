///|
/// Run with the workspace owner's uid so edits work on Linux bind mounts.
pub async fn limits(
  name : String,
  workspace : String,
  network~ : Bool = false,
) -> Array[String] {
  let (status, uid, _) = @process.collect_output("id", ["-u"])
  guard status == 0 else { fail("cannot determine workspace owner") }
  [
    "run",
    "--name",
    name,
    "--label",
    "moonharbor.trial=" + name,
    if network {
      "--network=bridge"
    } else {
      "--network=none"
    },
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
  ]
}
