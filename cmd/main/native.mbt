///|
async fn native_agent(path : String) -> Bool {
  guard @toml.parse(read(path + "/agent.toml")) is TomlTable(t) else {
    fail("invalid agent manifest")
  }
  match t.get("runtime") {
    Some(TomlString("moonbit-native")) => true
    None | Some(TomlString("docker")) => false
    _ => fail("expected runtime moonbit-native or docker")
  }
}

///|
/// Trusted workspace packages only. Never resolve a registry entry to a host binary.
async fn build_local(path : String) -> Agent {
  let name = manifest(path + "/agent.toml", "image")
  let base = @fs.realpath(".") + "/"
  guard @fs.realpath(path).strip_prefix(base) is Some(relative) else {
    fail(
      "Local MoonBit agents must be trusted workspace packages. Use docker:<directory> for a Linux build.",
    )
  }
  let pkg = relative.to_owned()
  println("Compiling trusted host agent: " + pkg)
  let (code, out, err) = @process.collect_output("moon", [
    "build",
    "--target",
    "native",
    "--release",
    "--output-json",
    "./" + pkg,
  ])
  guard code == 0 else {
    fail("native agent compilation failed: " + err.text() + out.text())
  }
  for line in out.text().split("\n") {
    if !line.is_empty() &&
      @json.parse(line)
      is { "$message_type": "artifact", "path": String(exe), .. } &&
      @fs.can_execute(exe) {
      return { name: "local:" + name, image: "", transport: Local(exe), }
    }
  }
  fail("moon build produced no executable")
}

///|
/// Stage only production MoonBit sources, never job logs or the host dependency cache.
async fn stage_pkg(src : String, dest : String) -> Unit {
  @fs.mkdir(dest, recursive=true)
  for file in @fs.readdir(src) {
    if file == "moon.pkg" ||
      (
        file.has_suffix(".mbt") &&
        !file.has_suffix("_test.mbt") &&
        !file.has_suffix("_wbtest.mbt")
      ) {
      @fs.write_file(dest + "/" + file, @fs.read_file(src + "/" + file))
    }
  }
}

///|
async fn build_linux(path : String, name : String) -> Unit {
  let context = @fs.tmpdir(prefix="moonharbor-")
  defer @fs.rmdir(context, recursive=true)
  let manifest_text = if @fs.can_read(path + "/moon.mod") {
    read(path + "/moon.mod")
  } else {
    "name = \"moonharbor/agent\"\nversion = \"0.1.0\"\npreferred_target = \"native\"\n"
  }
  @fs.write_file(context + "/moon.mod", manifest_text)
  stage_pkg(path, context + "/agent")
  let args = ["build", "-f", "environment/docker/native.Dockerfile", "-t", name]
  if @env.get_env_var("MOONBIT_VERSION") is Some(version) {
    args.append(["--build-arg", "MOONBIT_VERSION=" + version])
  }
  args.push(context)
  println("Building Linux agent: " + name)
  checked(args) |> ignore
}
