///|
test "trajectory store choice" {
  assert_eq(
    trajectory_store(None),
    HuggingFace("thomasiloveyousomuch/moonbitlangbench2.0"),
  )
  assert_eq(trajectory_store(Some("/tmp/x")), Dir("/tmp/x"))
  assert_eq(trajectory_store(Some("./x")), Dir("./x"))
  assert_eq(trajectory_store(Some("file:/tmp/x")), Dir("/tmp/x"))
  assert_eq(trajectory_store(Some("o/n")), HuggingFace("o/n"))
  assert_eq(
    trajectory_store(Some("")),
    HuggingFace("thomasiloveyousomuch/moonbitlangbench2.0"),
  )
}

///|
test "hugging face commands" {
  assert_eq(hf_upload_args("o/n", "/d", "msg"), [
    "upload", "o/n", "/d", ".", "--repo-type", "dataset", "--commit-message", "msg",
  ])
  let sha = "0123456789abcdef0123456789abcdef01234567"
  assert_eq(parse_revision("{\"id\":\"o/n\",\"sha\":\"\{sha}\"}"), Some(sha))
  assert_eq(parse_revision("{\"id\":\"o/n\"}"), None)
  assert_eq(parse_revision("not json"), None)
  assert_eq(parse_revision("{\"sha\":\"abc\"}"), None)
}

///|
async test "dir store" {
  let root = @fs.tmpdir(prefix="mh-traj-")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/src/runs/r/trials/t1", recursive=true)
  @fs.write_file(root + "/src/runs/r/trials/t1/trajectory.json", "{}")
  let r = push_trajectories(Dir(root + "/store"), root + "/src", "m")
  assert_eq(r.dataset, "local")
  assert_eq(r.revision, "local")
  assert_true(@fs.exists(root + "/store/runs/r/trials/t1/trajectory.json"))
}

///|
async test "hf token resolution" {
  let root = @fs.tmpdir(prefix="mh-hf-")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/home/.cache/huggingface", recursive=true)
  @fs.write_file(root + "/home/.cache/huggingface/token", "from-home\n")
  @fs.mkdir(root + "/hfhome")
  @fs.write_file(root + "/hfhome/token", "from-hfhome")
  @fs.write_file(root + "/explicit", "from-path")
  let home = Some(root + "/home")
  assert_eq(hf_token(Some("env"), None, None, home), Some("env"))
  assert_eq(hf_token(Some(""), None, None, home), Some("from-home"))
  assert_eq(hf_token(None, None, None, home), Some("from-home"))
  assert_eq(
    hf_token(None, None, Some(root + "/hfhome"), home),
    Some("from-hfhome"),
  )
  assert_eq(
    hf_token(None, Some(root + "/explicit"), Some(root + "/hfhome"), home),
    Some("from-path"),
  )
  assert_eq(hf_token(None, None, None, Some(root + "/nowhere")), None)
  assert_eq(hf_token(None, None, None, None), None)
}

///|
async test "dir store accepts a second push" {
  let root = @fs.tmpdir(prefix="mh-traj-")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/a/runs/r1/trials/t1", recursive=true)
  @fs.write_file(root + "/a/runs/r1/trials/t1/trajectory.json", "{}")
  @fs.mkdir(root + "/b/runs/r2/trials/t2", recursive=true)
  @fs.write_file(root + "/b/runs/r2/trials/t2/trajectory.json", "{}")
  let store = Dir(root + "/store")
  ignore(push_trajectories(store, root + "/a", "m"))
  ignore(push_trajectories(store, root + "/b", "m"))
  assert_true(@fs.exists(root + "/store/runs/r1/trials/t1/trajectory.json"))
  assert_true(@fs.exists(root + "/store/runs/r2/trials/t2/trajectory.json"))
}

///|
/// Fake `hf` and `curl` that record their arguments (and, for curl, the
/// header file it was handed) under `root`.
async fn fake_tools(root : String, hf_code : Int32) -> (String, String) {
  let hf = root + "/bin/hf"
  let curl = root + "/bin/curl"
  @fs.mkdir(root + "/bin", recursive=true)
  @fs.write_file(
    hf,
    "#!/bin/sh\nprintf '%s\\n' \"$@\" > '\{root}/hf.args'\nexit \{hf_code}\n",
  )
  @fs.write_file(
    curl,
    (
      $|#!/bin/sh
      $|printf '%s\{"\\n"}' "$@" > '\{root}/curl.args'
      $|prev=
      $|for a in "$@"; do
      $|  if [ "$prev" = "-H" ]; then
      $|    case "$a" in @*) cat "${a#@}" > '\{root}/curl.header';; esac
      $|  fi
      $|  prev="$a"
      $|done
      $|echo '{"sha":"0123456789abcdef0123456789abcdef01234567"}'
    ),
  )
  guard @process.run("chmod", ["755", hf, curl]) == 0 else {
    fail("chmod failed")
  }
  (hf, curl)
}

///|
async test "hugging face store with a token" {
  let root = @fs.tmpdir(prefix="mh-hf-")
  defer @fs.rmdir(root, recursive=true)
  let (hf, curl) = fake_tools(root, 0)
  @fs.mkdir(root + "/src/runs/r/trials/t1", recursive=true)
  let token = "hf_secretTokenValue123"
  let r = push_trajectories(
    HuggingFace("o/ds"),
    root + "/src",
    "Add trajectories",
    hf_exe=hf,
    curl_exe=curl,
    token=Some(token),
  )
  assert_eq(r.dataset, "o/ds")
  assert_eq(r.revision, "0123456789abcdef0123456789abcdef01234567")
  let hf_args = read(root + "/hf.args")
  assert_eq(
    hf_args,
    "upload\no/ds\n\{root}/src\n.\n--repo-type\ndataset\n--commit-message\nAdd trajectories\n",
  )
  let curl_args = read(root + "/curl.args")
  assert_true(curl_args.contains("-H\n@"))
  assert_true(
    curl_args.contains("https://huggingface.co/api/datasets/o/ds/revision/main"),
  )
  assert_eq(read(root + "/curl.header"), "Authorization: Bearer \{token}\n")
  // The token is only in the private header file, never in argv.
  assert_false(curl_args.contains(token))
  assert_false(hf_args.contains(token))
}

///|
async test "hugging face store without a token" {
  let root = @fs.tmpdir(prefix="mh-hf-")
  defer @fs.rmdir(root, recursive=true)
  let (hf, curl) = fake_tools(root, 0)
  @fs.mkdir(root + "/src", recursive=true)
  let r = push_trajectories(
    HuggingFace("o/ds"),
    root + "/src",
    "m",
    hf_exe=hf,
    curl_exe=curl,
    token=None,
  )
  assert_eq(r.revision, "0123456789abcdef0123456789abcdef01234567")
  assert_false(read(root + "/curl.args").contains("-H"))
  assert_false(@fs.exists(root + "/curl.header"))
}

///|
async test "hugging face upload failure" {
  let root = @fs.tmpdir(prefix="mh-hf-")
  defer @fs.rmdir(root, recursive=true)
  let (hf, curl) = fake_tools(root, 1)
  @fs.mkdir(root + "/src", recursive=true)
  let r = Ok(
    push_trajectories(
      HuggingFace("o/ds"),
      root + "/src",
      "m",
      hf_exe=hf,
      curl_exe=curl,
      token=None,
    ),
  ) catch {
    e => Err(e.to_string())
  }
  assert_true(r is Err(e) && e.contains("hf upload to o/ds failed"))
  assert_false(@fs.exists(root + "/curl.args"))
}
