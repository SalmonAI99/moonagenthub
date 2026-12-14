///|
/// Trusted directory transport. A release directory becomes visible by rename.
fn hub_root() -> String {
  @env.get_env_var("MOONHARBOR_HUB").unwrap_or(".moonharbor/hub")
}

///|
fn release_key(tag : String) -> String raise {
  let parts = tag.split(":").collect()
  guard parts.length() == 2 &&
    !parts[0].is_empty() &&
    !parts[1].is_empty() &&
    parts[1] != "latest" else {
    fail("use a versioned local tag, e.g. alice/mini:0.1.0")
  }
  for ch in tag {
    match ch {
      '0'..<='9' | 'a'..<='z' | 'A'..<='Z' | '.' | '-' | '_' | ':' | '/' => ()
      _ => fail("invalid hub tag")
    }
  }
  tag.replace_all(old="/", new="+")
}

///|
#derive(ToJson, FromJson)
struct Release {
  version : Int32
  tag : String
  image : String
  score : Json
}

///|
async fn load_release(dir : String) -> Release {
  let release : Release = @json.from_json(
    @json.parse(read(dir + "/release.json")),
  )
  guard release.version == 1 && release.image.has_prefix("sha256:") else {
    fail("invalid release")
  }
  release
}

///|
async fn catalog() -> Unit {
  let root = hub_root()
  if !@fs.exists(root) {
    println("No releases")
    return
  }
  for key in @fs.readdir(root, sort=true) {
    if @fs.can_read(root + "/" + key + "/release.json") {
      let item = load_release(root + "/" + key)
      println("hub:\{item.tag}  \{item.score.stringify()}")
    }
  }
}

///|
async fn fetch_release(tag : String) -> Agent {
  let dir = hub_root() + "/" + release_key(tag)
  let item = load_release(dir)
  guard item.tag == tag else { fail("hub tag mismatch") }
  if docker(["image", "inspect", item.image]).0 != 0 {
    checked(["image", "load", "-i", dir + "/agent.tar"]) |> ignore
  }
  guard checked(["image", "inspect", "--format", "{{.Id}}", item.image]) ==
    item.image else {
    fail("hub image mismatch")
  }
  image_agent("hub:" + tag, item.image)
}

///|
/// Benchmark a pinned image before publication; do not export private logs.
async fn publish(agent : Agent, cfg : Config) -> Unit {
  let root = hub_root()
  let key = release_key(agent.name)
  let dir = root + "/" + key
  guard !@fs.exists(dir) else { fail("release exists: bump the version") }
  let job = run(cfg, false, pinned=agent)
  let score = @json.parse(read(job + "/summary.json"))
  let release : Release = {
    version: 1,
    tag: agent.name,
    image: agent.image,
    score,
  }
  let staging = root + "/.upload-" + key + "-\{@env.now()}"
  @fs.mkdir(staging, recursive=true)
  errdefer @fs.rmdir(staging, recursive=true, allow_missing=true)
  checked(["image", "save", "-o", staging + "/agent.tar", agent.image])
  |> ignore
  @fs.write_file(
    staging + "/release.json",
    ToJson::to_json(release).stringify(indent=2),
  )
  @fs.write_file(
    staging + "/benchmark.json",
    ToJson::to_json(cfg).stringify(indent=2),
  )
  @fs.rename(staging, dir, replace=false)
  println("Published hub:" + agent.name + " to " + root)
}
