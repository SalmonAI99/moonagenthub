///|
async fn image_agent(name : String, image : String) -> Agent {
  let protocol = checked([
    "image", "inspect", "--format", "{{with .Config.Labels}}{{index . \"io.moonharbor.protocol\"}}{{end}}",
    image,
  ])
  let transport : @runner.Transport = match protocol {
    "autonomous-v1" | "" | "<no value>" => Docker
    "jsonl-v1" =>
      fail(
        "This image expects step requests. Rebuild it with an autonomous entrypoint.",
      )
    _ => fail("Unsupported agent protocol: " + protocol)
  }
  { name, image, transport, }
}

///|
async fn build(path : String) -> Agent {
  let name = manifest(path + "/agent.toml", "image")
  if native_agent(path) {
    build_linux(path, name)
  } else {
    checked(["build", "-t", name, path]) |> ignore
  }
  image_agent(name, resolve_image(name))
}

///|
async fn scaffold(name : String) -> Unit {
  guard !name.is_empty() && !name.has_prefix("-") && !name.has_prefix("_") else {
    fail("name must start with a letter or digit")
  }
  for c in name {
    match c {
      'a'..<='z' | '0'..<='9' | '_' | '-' => ()
      _ => fail("use lowercase letters, digits, _ or -")
    }
  }
  let path = "agents/" + name
  guard !@fs.exists(path) else { fail("already exists: " + path) }
  @fs.mkdir(path, recursive=true)
  for file in ["main.mbt", "moon.pkg"] {
    @fs.write_file(path + "/" + file, read("examples/moonagent/" + file))
  }
  @fs.write_file(
    path + "/agent.toml",
    read("examples/moonagent/agent.toml").replace_all(
      old="moonagent:",
      new=name + ":",
    ),
  )
  println(
    "Edit " +
    path +
    "/main.mbt, then run ./moonharbor run --agent " +
    path +
    " --dataset examples/tasks/greeting",
  )
}

///|
async fn resolve_agent(name : String) -> Agent {
  if name.strip_prefix("hub:") is Some(tag) {
    return fetch_release(tag.to_owned())
  }
  if name.strip_prefix("docker:") is Some(path) {
    return build(path.to_owned())
  }
  if name.strip_prefix("local:") is Some(path) {
    guard native_agent(path.to_owned()) else {
      fail("local: requires a trusted moonbit-native source directory")
    }
    return build_local(path.to_owned())
  }
  match name {
    "oracle" | "nop" => { name, image: "", transport: Builtin, }
    "mini-swe" | "react" => build("agents/mini-swe")
    "openseek" => build("agents/openseek")
    "codex" => build("agents/codex")
    "claude-code" | "claude" => build("agents/claude-code")
    "pi" => build("agents/pi")
    _ if name.has_prefix("exec:") => {
      let exe = @fs.realpath(name[5:])
      guard @fs.can_execute(exe) else { fail("not executable: " + exe) }
      { name, image: "", transport: Local(exe), }
    }
    _ =>
      if @fs.can_read(name + "/agent.toml") {
        build(name)
      } else {
        image_agent(name, resolve_image(name))
      }
  }
}
