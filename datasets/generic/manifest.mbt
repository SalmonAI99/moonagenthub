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
