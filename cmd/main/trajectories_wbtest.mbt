///|
test "trajectory store choice" {
  assert_eq(
    trajectory_store(None),
    HuggingFace("SalmonAI99/moonharborhub-trajectories"),
  )
  assert_eq(trajectory_store(Some("/tmp/x")), Dir("/tmp/x"))
  assert_eq(trajectory_store(Some("./x")), Dir("./x"))
  assert_eq(trajectory_store(Some("file:/tmp/x")), Dir("/tmp/x"))
  assert_eq(trajectory_store(Some("o/n")), HuggingFace("o/n"))
  assert_eq(
    trajectory_store(Some("")),
    HuggingFace("SalmonAI99/moonharborhub-trajectories"),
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
