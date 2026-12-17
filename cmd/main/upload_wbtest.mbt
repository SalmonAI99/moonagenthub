///|
test "registry URLs and names" {
  assert_eq(
    github_repo("https://github.com/SalmonAI99/moonBench-submissions.git"),
    Some("SalmonAI99/moonBench-submissions"),
  )
  assert_eq(github_repo("git@github.com:o/r.git"), Some("o/r"))
  assert_eq(github_repo("/tmp/upstream.git"), None)
  assert_eq(slugify("1797-ab/Mini SWE"), "1797-ab-mini-swe")
  assert_eq(benchmark_of(".moonharbor/swe-agi-v3"), "swe-agi")
  assert_eq(benchmark_of("examples/tasks/"), "tasks")
  assert_eq(dataset_variant(".moonharbor/swe-agi-v4/csv"), "swe-agi-v4")
  assert_eq(dataset_variant("/home/u/examples/tasks"), "tasks")
  // MoonBit SWE-bench: train and test are variants of one benchmark.
  assert_eq(benchmark_of("../swe-bench-mbt/out/moonbit-swe-test"), "moonbit-swe")
  assert_eq(
    dataset_variant("out/moonbit-swe-test/moonbitlang__async-745"),
    "moonbit-swe-test",
  )
}

///|
async test "package_job writes registry runs without local paths" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = root + "/1797000000000-abc"
  let task = root + "/data/swe-agi/toml"
  @fs.mkdir(job + "/trials/t1", recursive=true)
  @fs.mkdir(job + "/trials/t2", recursive=true)
  @fs.write_file(
    job + "/job.json",
    "{\"version\":1,\"config\":{\"dataset\":\"\{root}/data/swe-agi\",\"model\":\"m1\",\"samples\":1,\"steps\":20,\"timeout\":60,\"network\":false,\"inference_only\":true,\"forward\":[\"OPENAI_API_KEY\"]},\"agents\":[{\"name\":\"mini-swe\",\"image\":\"sha256:feed\"}]}",
  )
  @fs.write_file(
    job + "/trials/t1/result.json",
    "{\"version\":1,\"id\":\"t1\",\"agent\":\"mini-swe\",\"task\":\"\{task}\",\"image\":\"\",\"elapsed_ms\":\"5\",\"outcome\":{\"reason\":\"error\",\"steps\":0,\"score\":{\"passed\":false,\"reward\":0,\"detail\":\"\"}},\"error\":\"missing \{task}/solution.sh\"}",
  )
  @fs.write_file(
    job + "/trials/t1/trajectory.jsonl",
    "{\"task\":\"\{task}\"}\n",
  )
  @fs.write_file(job + "/trials/t1/agent.stdout", "not uploaded")
  // Unfinished trial: skipped.
  @fs.write_file(job + "/trials/t2/trajectory.jsonl", "")
  let staging = root + "/staging"
  let runs = package_job(job, staging)
  assert_eq(runs, [("swe-agi", "1797000000000-abc-mini-swe", "mini-swe")])
  let run = staging + "/benchmarks/swe-agi/runs/1797000000000-abc-mini-swe"
  let meta = @json.parse(read(run + "/run.json"))
  assert_true(
    meta
    is {
      "version": 1,
      "id": "1797000000000-abc-mini-swe",
      "benchmark": "swe-agi",
      "agent": "mini-swe",
      "model": "m1",
      "trials": 1,
      "config": {
        "steps": 20,
        "inference_only": true,
        "forward": ["OPENAI_API_KEY"],
        "dataset": "swe-agi",
        "image": "sha256:feed",
        ..
      },
      ..
    },
  )
  assert_false(read(run + "/run.json").contains(root))
  let result = read(run + "/trials/t1/result.json")
  assert_false(result.contains(root))
  assert_true(result.contains("\"task\":\"toml\""))
  assert_true(result.contains("missing toml/solution.sh"))
  assert_false(read(run + "/trials/t1/trajectory.jsonl").contains(root))
  assert_false(@fs.exists(run + "/trials/t1/agent.stdout"))
  assert_false(@fs.exists(run + "/trials/t2"))
}
