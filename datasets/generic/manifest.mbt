///|
pub async fn manifest(path : String, key : String) -> String {
  guard @toml.parse(@fs.read_file(path).text()) is TomlTable(t) &&
    t.get("version") is Some(TomlInteger(1L)) &&
    t.get(key) is Some(TomlString(s)) else {
    fail("\{path}: expected version = 1 and string \{key}")
  }
  guard s != "" && !s.has_prefix("-") else { fail("invalid image tag") }
  s
}
