///|
async test "stage_view" {
  let root = @fs.tmpdir(prefix="mh-view-")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/a", recursive=true)
  let a = fixture(root + "/a", root + "/data/swe-agi-v4", [
    "moonharbor-openseek:0.9.2",
  ])
  @fs.mkdir(root + "/b", recursive=true)
  let b = fixture(root + "/b", root + "/data/swe-agi-v3", [
    "moonharbor-openseek:0.9.2",
  ])
  let hub = root + "/hub"
  @fs.mkdir(hub + "/submissions-template/benchmarks/swe-agi-v4", recursive=true)
  @fs.mkdir(hub + "/submissions-template/agents", recursive=true)
  @fs.write_file(
    hub + "/submissions-template/benchmarks/swe-agi-v4/benchmark.toml",
    "name = \"x\"\n",
  )
  let dir = root + "/view"
  @fs.mkdir(dir + "/stale", recursive=true)
  assert_eq(stage_view([a, b], dir, hub), 1)
  assert_false(@fs.exists(dir + "/stale"))
  assert_true(
    @fs.exists(dir + "/data/runs/1797000000000-abc-openseek/run.json"),
  )
  assert_true(@fs.exists(dir + "/data/benchmarks/swe-agi-v4/benchmark.toml"))
}

///|
async test "signature changes" {
  let root = @fs.tmpdir(prefix="mh-view-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, root + "/data/swe-agi-v4", ["oracle"])
  let before = jobs_signature([job])
  @fs.mkdir(job + "/trials/t3")
  assert_eq(jobs_signature([job]), before)
  @fs.write_file(job + "/trials/t3/result.json", "{}")
  assert_true(jobs_signature([job]) != before)
}
