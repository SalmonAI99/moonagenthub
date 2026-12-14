///|
async fn docker(
  args : Array[String],
  input? : String,
) -> (Int32, String, String) {
  let (status, out, err) = if input is Some(file) {
    @process.collect_output(
      "docker",
      args,
      stdin=@process.redirect_from_file(file),
    )
  } else {
    @process.collect_output("docker", args)
  }
  (status, out.text(), err.text())
}

///|
async fn checked(args : Array[String]) -> String {
  let (code, out, err) = docker(args)
  guard code == 0 else { fail("docker " + args[0] + " failed: " + err) }
  out.trim().to_owned()
}

///|
async fn resolve_image(image : String) -> String {
  guard image != "" && !image.has_prefix("-") else { fail("invalid image") }
  if docker(["image", "inspect", image]).0 != 0 {
    checked(["pull", image]) |> ignore
  }
  checked(["image", "inspect", "--format", "{{.Id}}", image])
}

///|
/// Run with the workspace owner's uid so edits work on Linux bind mounts.
async fn limits(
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

///|
async fn cleanup(name : String) -> Unit nocancel {
  @async.protect_from_cancel(async fn() {
    let (code, _, err) = docker(["rm", "-f", name])
    if code != 0 && !err.contains("No such container") {
      println("Cleanup failed: " + name + " " + err)
    }
  })
}

///|
/// Only exit 1 means a wrong answer. Other verifier failures are errors.
async fn verify(name : String, file : String) -> @engine.Score {
  let (code, out, err) = docker(
    ["exec", "-i", name, "/bin/sh", "-eu"],
    input=file,
  )
  guard code == 0 || code == 1 else { fail("verifier error: " + err + out) }
  {
    passed: code == 0,
    reward: if code == 0 {
      1.0
    } else {
      0.0
    },
    detail: out + err,
  }
}
