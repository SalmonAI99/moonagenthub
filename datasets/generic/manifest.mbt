///|
async fn table(path : String) -> Map[String, @toml.TomlValue] {
  guard @toml.parse(@fs.read_file(path).text()) is TomlTable(t) &&
    t.get("version") is Some(TomlInteger(1L)) else {
    fail("\{path}: expected version = 1")
  }
  t
}

///|
pub async fn manifest(path : String, key : String) -> String {
  guard table(path).get(key) is Some(TomlString(s)) else {
    fail("\{path}: expected version = 1 and string \{key}")
  }
  guard s != "" && !s.has_prefix("-") else { fail("invalid image tag") }
  s
}

///|
/// An optional string key. Present but not a string is an error.
pub async fn optional(path : String, key : String) -> String? {
  match table(path).get(key) {
    None => None
    Some(TomlString(s)) => Some(s)
    Some(_) => fail("\{path}: \{key} must be a string")
  }
}

///|
/// An optional array of strings, empty when missing.
pub async fn strings(path : String, key : String) -> Array[String] {
  match table(path).get(key) {
    None => []
    Some(TomlArray(items)) =>
      items.map(item => {
        guard item is TomlString(s) else {
          fail("\{path}: \{key} must be an array of strings")
        }
        s
      })
    Some(_) => fail("\{path}: \{key} must be an array of strings")
  }
}

///|
/// An optional boolean key, false when missing.
pub async fn flag(path : String, key : String) -> Bool {
  match table(path).get(key) {
    None => false
    Some(TomlBoolean(b)) => b
    Some(_) => fail("\{path}: \{key} must be true or false")
  }
}

///|
/// Optional task container limits. Missing keys keep the defaults; values of
/// the wrong type or out of range are errors, never silently clamped.
pub async fn resources(path : String) -> @task.Resources {
  resources_of(table(path)) catch {
    Failure(msg) => fail("\{path}: \{msg}")
    e => raise e
  }
}

///|
fn resources_of(
  t : Map[String, @toml.TomlValue],
) -> @task.Resources raise Failure {
  let base = @task.Resources::default()
  fn int(
    key : String,
    low : Int32,
    high : Int32,
    default : Int32,
  ) -> Int32 raise Failure {
    match t.get(key) {
      None => default
      Some(TomlInteger(n)) if n >= low.to_int64() && n <= high.to_int64() =>
        n.to_int()
      _ => fail("\{key} must be an integer from \{low} to \{high}")
    }
  }
  let memory_mb = int("memory_mb", 64, 1048576, base.memory_mb)
  let pids = int("pids", 16, 1000000, base.pids)
  let cpus = match t.get("cpus") {
    None => base.cpus
    Some(TomlInteger(n)) if n >= 1L && n <= 256L => n.to_double()
    Some(TomlFloat(x)) if x >= 0.1 && x <= 256.0 => x
    _ => fail("cpus must be a number from 0.1 to 256")
  }
  { memory_mb, cpus, pids, }
}

///|
fn rejects(t : Map[String, @toml.TomlValue]) -> Bool {
  try resources_of(t) catch {
    _ => true
  } noraise {
    _ => false
  }
}

///|
test "resources default and override" {
  assert_eq(resources_of({}), @task.Resources::default())
  let t : Map[String, @toml.TomlValue] = {
    "memory_mb": TomlInteger(4096L),
    "cpus": TomlFloat(1.5),
    "pids": TomlInteger(1024L),
  }
  assert_eq(resources_of(t), { memory_mb: 4096, cpus: 1.5, pids: 1024, })
  assert_eq(resources_of({ "cpus": TomlInteger(2L) }).cpus, 2.0)
  assert_true(rejects({ "memory_mb": TomlInteger(8L) }))
  assert_true(rejects({ "cpus": TomlString("2") }))
  assert_true(rejects({ "pids": TomlFloat(64.0) }))
}

///|
/// `workdir` is an absolute, normalized directory that MoonHarbor does not
/// already use: not `/`, `/work`, `/tmp`, `/moonharbor` or kernel filesystems.
pub fn workdir_path(value : String) -> Bool {
  guard value.strip_prefix("/") is Some(rest) && rest != "" else {
    return false
  }
  let parts = rest.split("/").collect()
  parts.iter().all(part => part != "" && part != "." && part != "..") &&
  !["work", "tmp", "moonharbor", "proc", "sys", "dev", "instruction.md"].contains(
    parts[0].to_owned(),
  )
}

///|
test "workdir_path" {
  assert_true(workdir_path("/app"))
  assert_true(workdir_path("/testbed/src"))
  assert_false(workdir_path(""))
  assert_false(workdir_path("/"))
  assert_false(workdir_path("app"))
  assert_false(workdir_path("/app/"))
  assert_false(workdir_path("/app/../etc"))
  assert_false(workdir_path("/work"))
  assert_false(workdir_path("/work/app"))
  assert_false(workdir_path("/tmp/app"))
  assert_false(workdir_path("/proc"))
}

///|
/// `platform` is os/arch or os/arch/variant in Docker's lowercase form.
pub fn platform_name(value : String) -> Bool {
  let parts = value.split("/").collect()
  (parts.length() == 2 || parts.length() == 3) &&
  parts
  .iter()
  .all(part => {
    part != "" && part.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '_'))
  })
}

///|
test "platform_name" {
  assert_true(platform_name("linux/amd64"))
  assert_true(platform_name("linux/arm64/v8"))
  assert_false(platform_name(""))
  assert_false(platform_name("amd64"))
  assert_false(platform_name("linux/amd64/v8/x"))
  assert_false(platform_name("linux/AMD64"))
  assert_false(platform_name("--platform"))
}

///|
/// `compose` names a file inside the task directory, never outside it.
pub fn compose_path(value : String) -> Bool {
  value != "" &&
  !value.has_prefix("/") &&
  !value.has_prefix("-") &&
  value.split("/").all(part => part != "" && part != "." && part != "..")
}

///|
test "compose_path stays inside the task directory" {
  assert_true(compose_path("compose.yaml"))
  assert_true(compose_path("env/compose.yaml"))
  assert_false(compose_path(""))
  assert_false(compose_path("/etc/compose.yaml"))
  assert_false(compose_path("../compose.yaml"))
  assert_false(compose_path("env//compose.yaml"))
  assert_false(compose_path("-f"))
}

///|
/// An artifact is an absolute, normalized path other than `/`.
pub fn artifact_path(value : String) -> Bool {
  guard value.strip_prefix("/") is Some(rest) && rest != "" else {
    return false
  }
  rest.split("/").all(part => part != "" && part != "." && part != "..")
}

///|
test "artifact_path" {
  assert_true(artifact_path("/app/out.json"))
  assert_true(artifact_path("/tmp/agent.patch"))
  assert_false(artifact_path("/"))
  assert_false(artifact_path("app/x"))
  assert_false(artifact_path("/app/../etc"))
}
