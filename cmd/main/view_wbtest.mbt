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
  @fs.mkdir(dir + "/stage/stale", recursive=true)
  @fs.mkdir(dir + "/site", recursive=true)
  @fs.write_file(dir + "/site/index.html", "live")
  assert_eq(stage_view([a, b], dir, hub), 1)
  assert_false(@fs.exists(dir + "/stage/stale"))
  assert_true(@fs.exists(dir + "/site/index.html"))
  assert_true(
    @fs.exists(dir + "/stage/data/runs/1797000000000-abc-openseek/run.json"),
  )
  assert_true(
    @fs.exists(dir + "/stage/data/benchmarks/swe-agi-v4/benchmark.toml"),
  )
  let meta = @json.parse(
    read(dir + "/stage/data/runs/1797000000000-abc-openseek/run.json"),
  )
  assert_true(
    meta
    is {
      "trajectories": {
        "dataset": "local",
        "revision": "local",
        "trials": ["t1"],
        ..
      },
      ..
    },
  )
  assert_true(
    @fs.exists(
      dir +
      "/stage/trajectories/runs/1797000000000-abc-openseek/trials/t1/trajectory.json",
    ),
  )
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
