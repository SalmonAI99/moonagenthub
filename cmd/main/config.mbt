///|
#derive(ToJson)
struct Config {
  dataset : String
  agents : Array[String]
  model : String
  concurrency : Int32
  samples : Int32
  timeout : Int32
  steps : Int32
  network : Bool
  forward : Array[String]
}

///|
fn number(s : String, maximum : Int32) -> Int32 raise {
  let n : Int32 = @json.from_json(@json.parse(s))
  guard n > 0 && n <= maximum else { fail("expected 1..\{maximum}") }
  n
}

///|
fn config(ctx : @admiral.Context, release? : String) -> Config raise {
  let dataset = ctx.get_string_required("dataset")
  let agents = match release {
    Some(tag) => [tag]
    None => ctx.get_strings("agent")
  }
  let model = ctx.get_string("model").unwrap_or("")
  let concurrency = number(ctx.get_string_required("concurrency"), 64)
  let samples = number(ctx.get_string_required("samples"), 1000)
  let timeout = number(ctx.get_string_required("timeout"), 86400)
  let steps = number(ctx.get_string_required("steps"), 10000)
  let network = match ctx.get_string_required("agent-network") {
    "bridge" => true
    "none" => false
    _ => fail("--agent-network must be bridge or none")
  }
  let forward = ctx.get_strings("agent-env")
  for v in forward {
    guard !v.is_empty() &&
      !v.contains("=") &&
      !v.has_prefix("MOONHARBOR_") &&
      @env.get_env_var(v) is Some(_) else {
      fail(
        "--agent-env requires a defined environment variable NAME, not a value",
      )
    }
  }
  guard dataset != "" && !agents.is_empty() else {
    fail("--dataset and --agent required")
  }
  {
    dataset,
    agents,
    model,
    concurrency,
    samples,
    timeout,
    steps,
    network,
    forward,
  }
}

///|
async fn read(path : String) -> String {
  @fs.read_file(path).text()
}

///|
async fn manifest(path : String, key : String) -> String {
  guard @toml.parse(read(path)) is TomlTable(t) &&
    t.get("version") is Some(TomlInteger(1L)) &&
    t.get(key) is Some(TomlString(s)) else {
    fail("\{path}: expected version = 1 and string \{key}")
  }
  guard s != "" && !s.has_prefix("-") else { fail("invalid image tag") }
  s
}

///|
#derive(ToJson)
struct Task {
  path : String
  instruction : String
  image : String
}

///|
async fn discover(root : String) -> Array[Task] {
  let paths = if @fs.exists(root + "/task.toml") {
    [root]
  } else {
    @fs.readdir(root, sort=true).map(x => root + "/" + x)
  }
  let images : Map[String, String] = Map([])
  let tasks = []
  for path in paths {
    if !@fs.can_read(path + "/task.toml") {
      continue
    }
    let tag = manifest(path + "/task.toml", "image")
    if !images.contains(tag) {
      images[tag] = resolve_image(tag)
    }
    guard @fs.can_read(path + "/verify.sh") else {
      fail(path + ": missing verify.sh")
    }
    tasks.push(Task::{
      path,
      instruction: read(path + "/instruction.md"),
      image: images[tag],
    })
  }
  guard !tasks.is_empty() else { fail("no tasks found: " + root) }
  tasks
}

///|
#derive(ToJson)
struct Agent {
  name : String
  image : String
  transport : Transport
}

///|
#derive(ToJson)
enum Transport {
  Builtin
  Local(String)
  Docker
}

///|
async fn image_agent(name : String, image : String) -> Agent {
  let protocol = checked([
    "image", "inspect", "--format", "{{with .Config.Labels}}{{index . \"io.moonharbor.protocol\"}}{{end}}",
    image,
  ])
  let transport = match protocol {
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
  match name {
    "oracle" | "nop" => { name, image: "", transport: Builtin, }
    "react" => build_local("agents/mini-swe")
    _ if name.has_prefix("exec:") => {
      let exe = @fs.realpath(name[5:])
      guard @fs.can_execute(exe) else { fail("not executable: " + exe) }
      { name, image: "", transport: Local(exe), }
    }
    _ =>
      if @fs.can_read(name + "/agent.toml") {
        if native_agent(name) {
          build_local(name)
        } else {
          build(name)
        }
      } else {
        image_agent(name, resolve_image(name))
      }
  }
}
