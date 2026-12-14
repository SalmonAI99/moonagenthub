///|
pub async fn docker(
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
pub async fn checked(args : Array[String]) -> String {
  let (code, out, err) = docker(args)
  guard code == 0 else { fail("docker " + args[0] + " failed: " + err) }
  out.trim().to_owned()
}

///|
pub async fn resolve_image(image : String) -> String {
  guard image != "" && !image.has_prefix("-") else { fail("invalid image") }
  if docker(["image", "inspect", image]).0 != 0 {
    checked(["pull", image]) |> ignore
  }
  checked(["image", "inspect", "--format", "{{.Id}}", image])
}

///|
pub async fn cleanup(name : String) -> Unit nocancel {
  @async.protect_from_cancel(async fn() {
    let (code, _, err) = docker(["rm", "-f", name])
    if code != 0 && !err.contains("No such container") {
      println("Cleanup failed: " + name + " " + err)
    }
  })
}
