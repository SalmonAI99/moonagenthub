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
/// With `platform` (such as linux/amd64), a local image for another platform
/// does not count: the image is pulled for the requested one.
pub async fn resolve_image(image : String, platform? : String) -> String {
  guard image != "" && !image.has_prefix("-") else { fail("invalid image") }
  let (code, found, _) = docker([
    "image", "inspect", "--format", "{{.Os}}/{{.Architecture}}", image,
  ])
  match platform {
    None =>
      if code != 0 {
        println("Pulling \{image} ...")
        checked(["pull", image]) |> ignore
      }
    Some(p) =>
      // Compare os/arch only; a variant such as arm64/v8 is not reported here.
      if code != 0 || !p.has_prefix(found.trim().to_owned()) {
        println("Pulling \{image} (\{p}) ...")
        checked(["pull", "--platform", p, image]) |> ignore
      }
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
