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
